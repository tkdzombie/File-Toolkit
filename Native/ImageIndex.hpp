#pragma once
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <algorithm>
#include <iomanip>
#include <ostream>
#include <set>
#include <sstream>
#include <stdexcept>
#include <vector>

// JSON for one safe route to each image object. The Swift side follows that
// route through Core Graphics. A changed stream updates every use of the image,
// including shared forms, so never descend into a form twice or follow cycles.
class ImageIndex {
    std::set<QPDFObjGen> seen;
    std::vector<std::string> path;
    size_t remaining = 64'000'000;
    size_t budget = 250'000;
    std::ostream& out;
    bool first{true};

    bool visit(std::string const& name, QPDFObjectHandle const& object) {
        if (!budget) throw std::runtime_error("Too many PDF resources");
        --budget;
        // Leave names that cannot round-trip through UTF-8 C strings alone.
        if (name.size() < 2 || name.size() > 256 || name[0] != '/' ||
            !std::all_of(name.begin(),name.end(),[](unsigned char c) {return c >= 32 && c <= 126;}))
            return false;
        return object.isIndirect() && seen.insert(object.getObjGen()).second;
    }

    void collect(QPDFPageObjectHelper& page) {
        for (auto& [name,image] : page.getImages()) {
            if (!visit(name,image)) continue;
            auto dict = image.getDict();
            auto w = dict.getKey("/Width"), h = dict.getKey("/Height");
            if (!w.isInteger() || !h.isInteger()) continue;
            auto id = image.getObjGen();
            std::ostringstream json;
            json << "{\"object\":\"" << id.getObj() << ' ' << id.getGen() << " R\",\"width\":"
                 << w.getIntValue() << ",\"height\":" << h.getIntValue() << ",\"path\":[";
            for (auto const& form : path) json << std::quoted(form) << ',';
            json << std::quoted(name) << "]}";
            auto line = json.str();
            if (line.size() > remaining) throw std::runtime_error("Image index too large");
            remaining -= line.size();
            if (!first) out << ',';
            out << line;
            first = false;
        }
        if (path.size() >= 20) return;
        for (auto& [name,form] : page.getFormXObjects()) {
            if (!visit(name,form) || !form.getDict().getKey("/Resources").isDictionary()) continue;
            path.push_back(name);
            QPDFPageObjectHelper child(form);
            collect(child);
            path.pop_back();
        }
    }

public:
    explicit ImageIndex(std::ostream& out): out(out) {}
    void write(QPDF& pdf) {
        out << "{\"pages\":[";
        size_t i = 0;
        for (auto& page : QPDFPageDocumentHelper(pdf).getAllPages()) {
            if (i) out << ',';
            out << "{\"pageposfrom1\":" << ++i << ",\"images\":[";
            first = true;
            collect(page);
            out << "]}";
        }
        out << "]}";
    }
};
