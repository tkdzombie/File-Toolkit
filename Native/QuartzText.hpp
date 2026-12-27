#pragma once
#include <qpdf/QPDF.hh>
#include <algorithm>
#include <charconv>
#include <cstdio>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

namespace quartz {
using Map = std::unordered_map<unsigned,unsigned>;

// Quartz encodes a run as <firstCID><lastCID><firstScalar>. Preserve non-BMP,
// array and other producers' records byte-for-byte. Only split a sequential
// range if at least one destination scalar is a known lookalike.
inline bool split(std::string const& row, Map const& mapping, std::vector<std::string>& out) {
    unsigned width = row.size() == 14 ? 2 : 4;
    auto number = [&row](size_t at, unsigned digits, unsigned& value) {
        if (row[at] != '<' || row[at+digits+1] != '>') return false;
        auto last = row.data()+at+digits+1;
        auto r = std::from_chars(row.data()+at+1,last,value,16);
        return r.ec == std::errc{} && r.ptr == last;
    };
    unsigned first, last, scalar;
    if ((row.size() != 18 && row.size() != 14) || !number(0,width,first) || !number(width+2,width,last) ||
        !number(2*width+4,4,scalar) ||
        last < first || scalar > 0x2FD5 || scalar+last-first < 0x2E80 || scalar+last-first > 0xffff) {
        out.push_back(row);
        return false;
    }
    auto emit = [&out,width](unsigned a, unsigned b, unsigned c) {
        char record[40];
        std::snprintf(record,sizeof(record),"<%0*x><%0*x><%04x>",int(width),a,int(width),b,c);
        out.emplace_back(record);
    };
    unsigned begin = first;
    for (unsigned i = std::max(scalar,0x2E80U); i <= std::min(scalar+last-first,0x2FD5U); ++i) {
        auto replacement = mapping.find(i);
        if (replacement == mapping.end()) continue;
        unsigned gid = first+i-scalar;
        if (gid > begin) emit(begin,gid-1,scalar+begin-first);
        emit(gid,gid,replacement->second);
        begin = gid+1;
    }
    if (begin == first) { out.push_back(row); return false; }
    if (begin <= last) emit(begin,last,scalar+begin-first);
    return true;
}

inline void normalize(QPDF& pdf, Map const& mapping) {
    for (auto obj : pdf.getAllObjects()) {
        if (!obj.isDictionary() || !obj.getKey("/Type").isNameAndEquals("/Font")) continue;
        auto table = obj.getKey("/ToUnicode");
        if (!table.isStream()) continue;
        auto bytes = table.getStreamData();
        if (bytes->getSize() > (8u<<20)) continue;
        std::istringstream input(std::string(reinterpret_cast<char const*>(bytes->getBuffer()),bytes->getSize()));
        std::ostringstream output;
        std::string line;
        bool changed = false, valid = true;
        while (std::getline(input,line)) {
            if (!line.ends_with(" beginbfrange")) { output << line << '\n'; continue; }
            auto end = line.data() + line.find(' ');
            unsigned count = 0;
            auto r = std::from_chars(line.data(),end,count);
            if (r.ec != std::errc{} || r.ptr != end || count == 0 || count > 100) { valid = false; break; }
            std::vector<std::string> ranges;
            for (unsigned i = 0; i < count && std::getline(input,line); ++i) {
                if (split(line,mapping,ranges)) changed = true;
            }
            if (!std::getline(input,line) || line != "endbfrange") { valid = false; break; }
            for (size_t i = 0; i < ranges.size(); i += 100) {
                size_t n = std::min<size_t>(100,ranges.size()-i);
                output << n << " beginbfrange\n";
                for (size_t j = i; j < i+n; ++j) output << ranges[j] << '\n';
                output << "endbfrange\n";
            }
        }
        if (valid && changed)
            table.replaceStreamData(output.str(),QPDFObjectHandle::newNull(),QPDFObjectHandle::newNull());
    }
}
}
