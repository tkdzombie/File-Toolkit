#pragma once
#include "ContentParts.hpp"
#include <memory>
#include <optional>
#include <set>

namespace content {
using Box=Object::Rectangle;
inline bool orthogonal(QPDFMatrix const& m) {
    double det=m.a*m.d-m.b*m.c;
    return std::isfinite(m.a+m.b+m.c+m.d+m.e+m.f+det) && std::abs(det)>1e-12 &&
        ((std::abs(m.b)<1e-10 && std::abs(m.c)<1e-10) ||
         (std::abs(m.a)<1e-10 && std::abs(m.d)<1e-10));
}
inline bool valid(Box const& box) {
    return std::isfinite(box.llx+box.lly+box.urx+box.ury) && box.llx<box.urx && box.lly<box.ury;
}
inline Box intersection(Box const& a, Box const& b) {
    return {std::max(a.llx,b.llx),std::max(a.lly,b.lly),std::min(a.urx,b.urx),std::min(a.ury,b.ury)};
}

// An invocation is one use of a stream. A single PDF object may be painted
// several times under different transforms, resource names and clipping boxes.
struct Invocation {
    Page page;
    Parts body;
    QPDFMatrix outer; // PDFium has already included this form's own /Matrix.
    std::optional<Box> bounds;
    std::vector<std::string> path;
    std::vector<size_t> ids;
    std::map<size_t,std::unique_ptr<Invocation>> children;
    bool detached=false;

    explicit Invocation(Page page,QPDFMatrix outer={},QPDFMatrix initial={},std::optional<Box> clip={}):
        page(page),body(this->page,initial),outer(outer),bounds(clip) {}

    void tag(QPDF& pdf,std::string const& prefix,std::set<QPDFObjGen>& used) {
        // Mark each shared stream only once. Tags are local to that stream.
        if (used.insert(page.getObjectHandle().getObjGen()).second)
            replaceContents(pdf,page,body.tagged(prefix));
        for (auto& pair:children) pair.second->tag(pdf,prefix,used);
    }

    void prepare() {
        if (detached) return;
        auto handle=page.getObjectHandle();
        if (handle.isStream()) {
            auto copy=handle.copyStream();
            auto resources=handle.getDict().getKey("/Resources").unsafeShallowCopy();
            copy.getDict().replaceKey("/Resources",resources);
            page=Page(copy);
        }
        detached=true;
    }
    // Clone the changed path from leaf to page. Repeated references to the
    // original retain the original object, dictionary and resource names.
    bool commit(QPDF& pdf) {
        Object objects;
        size_t sequence=0;
        for (auto& [at,child]:children) {
            if (!child->commit(pdf)) continue;
            prepare();
            if (!objects.isInitialized()) {
                auto resources=page.getAttribute("/Resources",true);
                objects=resources.getKey("/XObject").unsafeShallowCopy();
                resources.replaceKey("/XObject",objects);
            }
            std::string key;
            do { key="/FTForm"+std::to_string(++sequence); } while (objects.hasKey(key));
            objects.replaceKey(key,child->page.getObjectHandle());
            auto range=body.parts.at(at).paint;
            body.edits.push_back({range.start,range.end," "+key+" Do "});
        }
        if (body.edits.empty()) return false;
        prepare();
        body.apply();
        replaceContents(pdf,page,body.raw);
        return true;
    }
};

struct Located {
    Invocation* owner{};
    size_t local{};
};

class Placements {
    std::set<QPDFObjGen> ancestors;
    size_t count{},bytes{};
    std::unique_ptr<Invocation> descend(Invocation& parent,Part const& part,Object form) {
        if (part.hidden || !form.isStream() || !form.isIndirect() || ancestors.contains(form.getObjGen()))
            return nullptr;
        auto dict=form.getDict();
        if (!dict.getKey("/Subtype").isNameAndEquals("/Form") ||
            !dict.getKey("/Resources").isDictionary() || !dict.getKey("/BBox").isRectangle() ||
            dict.hasKey("/Ref") || dict.hasKey("/OC") || dict.hasKey("/F") ||
            dict.hasKey("/OPI") || dict.hasKey("/StructParents") || dict.hasKey("/StructParent"))
            return nullptr;
        auto matrix=part.ctm;
        if (dict.hasKey("/Matrix")) {
            auto own=dict.getKey("/Matrix");
            if (!own.isMatrix()) return nullptr;
            matrix.concat(own.getArrayAsMatrix());
        }
        if (!orthogonal(matrix) || !orthogonal(part.ctm)) return nullptr;
        auto box=matrix.transformRectangle(dict.getKey("/BBox").getArrayAsRectangle());
        if (parent.bounds) box=intersection(*parent.bounds,box);
        if (!valid(box)) return nullptr;
        require(++count<=1024);
        try {
            return std::make_unique<Invocation>(Page(form),part.ctm,matrix,box);
        } catch (std::runtime_error const&) {
            // E.g. inline images or an unsupported local operation.
            return nullptr;
        }
    }
    void visit(Invocation& node) {
        auto ref=node.page.getObjectHandle().getObjGen();
        require(ancestors.insert(ref).second);
        bytes+=node.body.raw.size();
        require(bytes<=64000000);
        auto resources=node.page.getAttribute("/Resources",false);
        auto objects=resources.isDictionary() ? resources.getKey("/XObject") : Object::newNull();
        for (size_t i=0;i<node.body.parts.size();++i) {
            require(slots.size()<60000);
            auto const& part=node.body.parts[i];
            node.ids.push_back(slots.size());
            slots.push_back({&node,i});
            if (!part.image || !objects.isDictionary()) continue;
            auto child=objects.getKey(part.imageName);
            if (!child.isStream() || !child.getDict().getKey("/Subtype").isNameAndEquals("/Form")) continue;
            slots.back()={}; // No command can target the form wrapper itself.
            if (ancestors.size()>12) continue;
            auto call=descend(node,part,child);
            if (!call) continue;
            call->path=node.path;
            call->path.push_back(part.imageName);
            visit(*call);
            node.children.emplace(i,std::move(call));
            slots.emplace_back(); // Do not join adjacent text across a boundary.
        }
        ancestors.erase(ref);
    }
public:
    Invocation root;
    std::vector<Located> slots;
    explicit Placements(Page page):root(page) { visit(root); }
    void tag(QPDF& pdf,std::string const& prefix) {
        std::set<QPDFObjGen> used;
        root.tag(pdf,prefix,used);
    }
};
} // namespace content
