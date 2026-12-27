#pragma once
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFMatrix.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <qpdf/QPDFWriter.hh>
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <map>
#include <sstream>
#include <stdexcept>
#include <vector>
#include "ContentClip.hpp"

// Retain original operators, fonts, paths, color profiles and marked content
// verbatim. Only the selected paint operations will be changed.
namespace content {
using Object = QPDFObjectHandle;
using Page = QPDFPageObjectHelper;

inline void require(bool ok) {
    if (!ok) throw std::runtime_error("Unsupported page content");
}
struct Range {
    size_t start, end;
    std::string view(std::string const& source) const {
        return source.substr(start,end-start);
    }
};
struct Part {
    Range paint;
    Range group;
    QPDFMatrix ctm;
    bool image;
    bool movable;
    Range label{};
    bool hidden{};
    std::string alternative{};
    size_t before{};
    std::string imageName{};
    Clip clip{};
};
struct Drawing {
    std::string commands;
    std::optional<QPDFMatrix> image{};
};
inline std::string data(Page& page) {
    auto object = page.getObjectHandle();
    if (object.isStream()) {
        auto bytes=object.getStreamData();
        require(bytes->getSize()<16000000);
        return {reinterpret_cast<char const*>(bytes->getBuffer()),bytes->getSize()};
    }
    page.coalesceContentStreams();
    auto streams = page.getPageContents();
    if (streams.empty()) return "";
    require(streams.size() == 1);
    auto bytes = streams[0].getStreamData();
    require(bytes->getSize() < 64000000);
    return std::string(reinterpret_cast<char const*>(bytes->getBuffer()),bytes->getSize());
}

class Parts: public Object::ParserCallbacks {
    std::vector<Object> args;
    std::vector<std::pair<QPDFMatrix,Clip>> stack;
    QPDFMatrix ctm;
    Clip clip;
    ClipPath paths;
    size_t start{}, textStart{}, textCount{}, firstText{};
    bool within = false;
    struct Span {
        bool protect;
        size_t first;
        Range label;
        size_t draws{};
        std::string value{};
    };
    std::vector<Span> spans;
    Object properties;

public:
    std::string raw;
    std::vector<Part> parts;
    bool plainImage=true;
    bool perceptual=false;
    explicit Parts(Page& page,QPDFMatrix matrix={}): ctm(matrix),raw(data(page)) {
        auto resources = page.getAttribute("/Resources",false);
        if (resources.isDictionary()) properties = resources.getKey("/Properties");
        if (raw.empty()) return;
        page.parseContents(this);
    }

    void handleObject(Object obj, size_t offset, size_t length) override {
        require(offset <= raw.size() && length <= raw.size()-offset);
        if (args.empty()) start = offset;
        if (!obj.isOperator()) {
            require(!obj.isInlineImage() && args.size() < 4096);
            args.push_back(obj);
            return;
        }
        auto op = obj.getOperatorValue();
        size_t end = offset + length;
        if (op=="ri" && args.size()==1 && args[0].isNameAndEquals("/Perceptual") && parts.empty())
            perceptual=true;
        else if (op!="cm" && op!="Do" && op!="q" && op!="Q") plainImage=false;
        paths.track(op,args,ctm,clip);
        if (op == "q") {
            require(stack.size() < 256);
            stack.emplace_back(ctm,clip);
        } else if (op == "Q") {
            require(!stack.empty());
            ctm = stack.back().first;
            clip = stack.back().second;
            stack.pop_back();
        } else if (op == "cm") {
            require(args.size() == 6);
            double m[6];
            for (int k = 0; k < 6; ++k) {
                require(args[k].isNumber());
                m[k] = args[k].getNumericValue();
            }
            ctm.concat({m[0],m[1],m[2],m[3],m[4],m[5]});
        } else if (op == "BT") {
            require(!within);
            within = true;
            textStart = offset;
            firstText = parts.size();
            textCount = 0;
        } else if (op == "ET") {
            if (within && textCount == 1 && parts.size() == firstText+1 && !parts.back().image) {
                parts.back().group = {textStart,end};
                parts.back().movable = true;
            }
            within = false;
        } else if (op == "BMC" || op == "BDC") {
            require(spans.size() < 128);
            bool protect = !spans.empty() && (spans.back().protect || spans.back().label.end);
            if (!args.empty() && args[0].isNameAndEquals("/OC")) protect=true;
            Range label{};
            std::string value;
            if (op == "BDC" && args.size() == 2) {
                auto attr = args.back();
                if (attr.isName() && properties.isInitialized() && properties.isDictionary())
                    attr = properties.getKey(attr.getName());
                // Quartz can wrap one ordinary glyph in /ActualText. Treat
                // that label as part of the object, but leave shared labels,
                // named properties and accessibility descriptions alone.
                if (!protect && args[0].isNameAndEquals("/Span") && args[1].isDictionary() &&
                    attr.getKeys().size() == 1 && attr.getKey("/ActualText").isString()) {
                    label = {start,end};
                    value = attr.getKey("/ActualText").getUTF8Value();
                    if (value.empty() || value.size() > 128) { protect = true; label = {}; }
                } else if (attr.isDictionary() && (attr.hasKey("/ActualText") || attr.hasKey("/Alt"))) protect = true;
            }
            spans.push_back({protect,parts.size(),label,0,value});
        } else if (op == "EMC") {
            require(!spans.empty());
            auto span = spans.back();
            spans.pop_back();
            if (span.label.end) {
                if (parts.size() == span.first+1 && !parts.back().image && span.draws == 1) {
                    parts.back().label = span.label;
                    parts.back().alternative = span.value;
                    if (span.label.start > parts.back().group.start) parts.back().movable = false;
                } else {
                    for (size_t i=span.first;i<parts.size();++i) parts[i].hidden = true;
                }
            }
        } else if (op == "Do" || op == "Tj" || op == "TJ") {
            bool image = op == "Do";
            if (!image) ++textCount;
            for (auto& span : spans) ++span.draws;
            if ((spans.empty() || !spans.back().protect) && args.size() == 1 &&
                ((image && !within && args[0].isName()) || (!image && within &&
                ((op == "Tj" && args[0].isString()) || (op == "TJ" && args[0].isArray()))))) {
                require(parts.size() < 30000);
                parts.push_back({{start,end},{start,end},ctm,image,image});
                parts.back().clip=clip;
                if (image) parts.back().imageName = args[0].getName();
                parts.back().before = image ? start : textStart;
            }
        } else if (op == "'" || op == "\"") {
            ++textCount;
            for (auto& span : spans) ++span.draws;
        }
        else if (op == "BI") require(false);
        args.clear();
    }
    void handleEOF() override {
        require(stack.empty() && !within && spans.empty() && args.empty());
    }

    // Temporary tags are only serialized to memory. PDFium reads the tags to
    // associate actual glyph/image bounds with the exact source byte ranges.
    std::string tagged(std::string const& prefix) const {
        std::string result;
        size_t cursor = 0;
        for (size_t i = 0; i < parts.size(); ++i) {
            Range r = parts[i].paint;
            require(r.start >= cursor);
            result.append(raw,cursor,r.start-cursor);
            result += " /" + prefix + std::to_string(i) + " BMC " + r.view(raw) + " EMC ";
            cursor = r.end;
        }
        return result + raw.substr(cursor);
    }
    static QPDFMatrix inverse(QPDFMatrix const& c) {
        double det = c.a*c.d-c.b*c.c;
        require(std::isfinite(det) && std::abs(det) > 1e-12);
        return {c.d/det,-c.b/det,-c.c/det,c.a/det,(c.c*c.f-c.d*c.e)/det,(c.b*c.e-c.a*c.f)/det};
    }
    static std::string precise(QPDFMatrix const& m) {
        // Image CTMs can scale the unit square by thousands. Rounding the
        // inverse to five decimals visibly shifts replacement images.
        require(std::isfinite(m.a+m.b+m.c+m.d+m.e+m.f));
        std::ostringstream numbers;
        numbers << std::fixed << std::setprecision(13)
                << m.a << ' ' << m.b << ' ' << m.c << ' ' << m.d << ' ' << m.e << ' ' << m.f;
        return numbers.str();
    }
    struct Edit {
        size_t start,end;
        std::string value;
    };
    Edit insertion(size_t index,Drawing const& paint) const {
        auto const& part = parts.at(index);
        size_t point = part.label.end ? std::min(part.label.start,part.before) : part.before;
        if (part.image && paint.image) {
            // Combine the two matrices before handing them to float renderers.
            // In particular, a mirror of unchanged size reuses the exact CTM.
            auto relative=inverse(part.ctm);
            relative.concat(*paint.image);
            auto delta=std::max({std::abs(relative.a-1),std::abs(relative.b),std::abs(relative.c),
                                 std::abs(relative.d-1),std::abs(relative.e),std::abs(relative.f)});
            auto placement=delta<1e-10 ? std::string{} : precise(relative)+" cm ";
            return {point,point," q "+placement+paint.commands+" Q "};
        }
        // Insert before the old operation, never at end of page. This preserves
        // paint order and text extraction order. New drawing uses PDF user space.
        auto reset = inverse(part.ctm);
        return {point,point," q\n" + precise(reset) + " cm\nBT 0 Tc 0 Tw 100 Tz 0 TL 0 Tr 0 Ts ET\n" +
                   paint.commands + "\nQ\n"};
    }
    // Multiple text operations can have the same BT insertion point. Stage
    // every change in original coordinates, then rewrite the page only once.
    std::vector<Edit> edits;
    void erase(size_t index) {
        auto const& part=parts.at(index);
        edits.push_back({part.paint.start,part.paint.end," "});
        if (part.label.end) edits.push_back({part.label.start,part.label.end," /Span BMC "});
    }
    void apply() {
        std::stable_sort(edits.begin(),edits.end(),[](Edit const& a,Edit const& b){
            return a.start==b.start ? a.end < b.end : a.start < b.start;
        });
        std::string output;
        size_t cursor=0;
        for (auto const& e: edits) {
            require(cursor<=e.start && e.start<=e.end && e.end<=raw.size());
            output.append(raw,cursor,e.start-cursor).append(e.value);
            require(output.size() < 64000000);
            cursor=e.end;
        }
        output.append(raw,cursor);
        require(output.size() < 64000000);
        raw.swap(output);
    }
    void transform(size_t index, QPDFMatrix const& target) {
        auto const& part = parts.at(index);
        require(part.movable);
        auto const& c = part.ctm;
        auto local = inverse(c);
        local.concat(target);
        local.concat(c);
        Range r = part.group;
        edits.push_back({r.start,r.end," q "+precise(local)+" cm "+r.view(raw)+" Q "});
    }
};

// Quartz uses the same short resource names in many PDFs. Import its resources
// with fresh names, so further edits can address the new text or image directly.
class Rename: public Object::ParserCallbacks {
public:
    std::map<std::string,std::string> names;
    std::string result;
    std::string original;
    size_t cursor{};
    void handleObject(Object obj, size_t offset, size_t length) override {
        require(!obj.isInlineImage() && offset <= original.size() && length <= original.size()-offset);
        if (!obj.isName()) return;
        auto found = names.find(obj.getName());
        if (found == names.end()) return;
        require(offset >= cursor);
        result.append(original,cursor,offset-cursor);
        result += found->second;
        cursor = offset + length;
    }
    void handleEOF() override { result += original.substr(cursor); }
};

inline Drawing importPaint(QPDF& pdf,Page& page,QPDF& extra,Page& incoming,bool image) {
    Rename change;
    change.original = data(incoming);
    require(!change.original.empty());
    auto source = incoming.getAttribute("/Resources",false);
    auto dest = page.getAttribute("/Resources",true);
    require(source.isDictionary() && dest.isDictionary());
    auto occupied = dest.getResourceNames();
    auto imported = pdf.copyForeignObject(source.isIndirect() ? source : extra.makeIndirectObject(source));
    int seq = 0;
    for (auto const& kind : imported.getKeys()) {
        auto group = imported.getKey(kind);
        if (!group.isDictionary()) continue;
        auto current = dest.getKey(kind);
        auto updated = current.isDictionary() ? current.shallowCopy() : Object::newDictionary();
        for (auto const& name : group.getKeys()) {
            auto& newName = change.names[name];
            if (newName.empty()) {
                do { newName = "/FT" + std::to_string(++seq); } while (occupied.contains(newName));
            }
            updated.replaceKey(newName,group.getKey(name));
        }
        dest.replaceKey(kind,updated);
    }
    if (image) {
        Parts overlay(incoming);
        if (overlay.plainImage && overlay.parts.size()==1 && overlay.parts.front().image) {
            auto const& part=overlay.parts.front();
            auto asset=source.getKey("/XObject").getKey(part.imageName);
            if (asset.isStream() && asset.getDict().getKey("/Subtype").isNameAndEquals("/Image")) {
                std::string intent=overlay.perceptual ? "/Perceptual ri " : "";
                return {intent+change.names.at(part.imageName)+" Do",part.ctm};
            }
        }
    }
    incoming.parseContents(&change);
    return {std::move(change.result)};
}

inline void replaceContents(QPDF& pdf,Page& page,std::string const& stream) {
    auto object=page.getObjectHandle();
    if (object.isStream()) {
        object.getDict().removeKey("/DL");
        object.replaceStreamData(stream,Object::newNull(),Object::newNull());
    } else object.replaceKey("/Contents",pdf.newStream(stream));
}
} // namespace content
