#pragma once
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <algorithm>
#include <array>
#include <cmath>
#include <ctime>
#include <iomanip>
#include <limits>
#include <sstream>
#include <stdexcept>
#include <string>

// The plan contains typed geometry and length-prefixed UTF-8 comments. No
// caller-supplied PDF syntax is parsed or concatenated into appearance streams.
namespace review {
using Obj = QPDFObjectHandle;
struct Point { double x = 0, y = 0; };
inline void check(bool value) {
    if (!value) throw std::runtime_error("Invalid review plan");
}
inline Obj real(double v) { return Obj::newReal(v,6); }
inline Point readPoint(std::istream& in) {
    Point p;
    in >> p.x >> p.y;
    check(in.good() && std::abs(p.x) <= 1e8 && std::abs(p.y) <= 1e8);
    return p;
}

inline void apply(QPDF& pdf,std::istream& in) {
    check(pdf.allowModifyAnnotation());
    auto pages = QPDFPageDocumentHelper::get(pdf).getAllPages();
    auto active = pages.size();
    Obj list;
    size_t total = 0;
    in >> total;
    check(in.good() && total && total <= 500000);
    for (size_t i = 0; i < total; ++i) {
        std::string kind, name;
        size_t index = 0, count = 0, length = 0;
        double r = 0, g = 0, b = 0;
        in >> index >> kind >> name >> r >> g >> b >> count >> length;
        check(in.good() && index < pages.size() && name.size()==36 && count && count<=32768 &&
              length <= 16384 && r>=0 && g>=0 && b>=0 && r<=1 && g<=1 && b<=1 && in.get()=='\n');
        const bool fill = kind=="Highlight";
        check(fill || kind=="Underline" || kind=="StrikeOut" || kind=="Squiggly");
        std::string text(length,'\0');
        in.read(text.data(),static_cast<std::streamsize>(length));
        check(in.good() && in.get()=='\n');
        auto page = pages.at(index).getObjectHandle();
        if (active!=index) {
            // Different pages may share an indirect /Annots array.
            check(active==pages.size() || index>active);
            active = index;
            auto old = page.getKey("/Annots");
            check(old.isNull() || old.isArray());
            list = old.isArray() ? old.shallowCopy() : Obj::newArray();
            page.replaceKey("/Annots",list);
        }
        auto coords = Obj::newArray();
        double left=1e9, bottom=1e9, right=-1e9, top=-1e9;
        std::ostringstream body;
        body << std::fixed << std::setprecision(6);
        body << "q " << (fill ? "/GS gs " : "1 J 1 j ") << r << " " << g << " " << b << (fill ? " rg\n" : " RG\n");
        for (size_t j = 0; j < count; ++j) {
            std::array<Point,4> quad;
            for (auto& p : quad) {
                p=readPoint(in);
                left=std::min(left,p.x); bottom=std::min(bottom,p.y);
                right=std::max(right,p.x); top=std::max(top,p.y);
                coords.appendItem(real(p.x));
                coords.appendItem(real(p.y));
            }
            auto op = [&](int n,char token) {
                auto p=quad.at(n);
                body << p.x << " " << p.y << " " << token << " ";
            };
            if (!fill) body << "q ";
            op(0,'m'); op(1,'l'); op(3,'l'); op(2,'l');
            if (fill) body << "h f\n";
            else {
                double weight=0;
                size_t segments=0;
                in >> weight >> segments;
                check(in.good() && weight>0 && weight<1e6 && segments>=2 && segments<=4097);
                body << "h W n " << weight << " w ";
                for (size_t k=0; k<segments; ++k) {
                    auto p=readPoint(in);
                    body << p.x << " " << p.y << (k ? " l " : " m ");
                }
                body << "S Q\n";
            }
        }
        check(right-left>1e-5 && top-bottom>1e-5);
        body << "Q\n";
        auto rect = Obj::newArray({real(left),real(bottom),real(right),real(top)});
        auto ap = pdf.newStream(body.str());
        auto d = ap.getDict();
        d.replaceKey("/Type",Obj::newName("/XObject"));
        d.replaceKey("/Subtype",Obj::newName("/Form"));
        d.replaceKey("/BBox",rect);
        d.replaceKey("/Resources",fill ? Obj::parse("<< /ExtGState << /GS << /Type /ExtGState /BM /Multiply /ca 0.38 /CA 0.38 >> >> >>") : Obj::newDictionary());
        auto appearance=Obj::newDictionary();
        appearance.replaceKey("/N",ap);
        auto note=Obj::newDictionary();
        note.replaceKey("/Type",Obj::newName("/Annot"));
        note.replaceKey("/Subtype",Obj::newName("/"+kind));
        note.replaceKey("/Rect",rect);
        note.replaceKey("/QuadPoints",coords);
        note.replaceKey("/C",Obj::newArray({real(r),real(g),real(b)}));
        note.replaceKey("/CA",real(fill ? 0.38 : 1));
        note.replaceKey("/F",Obj::newInteger(4));
        note.replaceKey("/P",page);
        note.replaceKey("/NM",Obj::newString(name));
        if (!text.empty()) note.replaceKey("/Contents",Obj::newUnicodeString(text));
        note.replaceKey("/AP",appearance);
        list.appendItem(pdf.makeIndirectObject(note));
    }
    in >> std::ws;
    check(in.eof());
}

// PDFKit may reorder the array or hide Popup entries. Identify the original
// using its page, subtype, geometry and exact plain text. Fail closed on ties.
inline void revise(QPDF& pdf,std::istream& in) {
    check(pdf.allowModifyAnnotation());
    size_t index=0, beforeSize=0, afterSize=0;
    std::string kind, action;
    in >> index >> kind >> action;
    check(in.good() && (kind=="Text" || kind=="Highlight" || kind=="Underline" ||
                        kind=="StrikeOut" || kind=="Squiggly"));
    auto ll=readPoint(in), ur=readPoint(in);
    in >> beforeSize >> afterSize;
    check(in.good() && in.get()=='\n' && beforeSize<=1048576 && afterSize<=16384 &&
          ((action=="delete" && !afterSize) || (action=="edit" && (kind!="Text" || afterSize))));
    std::string before(beforeSize,'\0'), after(afterSize,'\0');
    in.read(before.data(),static_cast<std::streamsize>(beforeSize));
    in.read(after.data(),static_cast<std::streamsize>(afterSize));
    check(in.good() && in.peek()==std::char_traits<char>::eof() && after.find('\0')==std::string::npos);
    auto pages=QPDFPageDocumentHelper::get(pdf).getAllPages();
    check(index<pages.size());
    auto page=pages.at(index).getObjectHandle();
    auto list=page.getKey("/Annots");
    check(list.isArray());
    auto target=Obj::newNull();
    auto close=[](double a,double b){ return std::abs(a-b)<0.001; };
    for (auto item:list.aitems()) {
        if (!item.isDictionary() || !item.getKey("/Subtype").isNameAndEquals("/"+kind)) continue;
        auto rect=item.getKey("/Rect");
        if (!rect.isRectangle()) continue;
        auto b=rect.getArrayAsRectangle();
        if (!close(b.llx,ll.x) || !close(b.lly,ll.y) || !close(b.urx,ur.x) || !close(b.ury,ur.y)) continue;
        auto contents=item.getKey("/Contents");
        check(contents.isString() || contents.isNull());
        if ((contents.isNull() ? std::string() : contents.getUTF8Value())!=before) continue;
        check(target.isNull());
        target=item;
    }
    check(target.isDictionary() && !target.hasKey("/IRT") && !target.hasKey("/State") &&
          !target.hasKey("/OC") && (!target.hasKey("/P") || target.getKey("/P").isSameObjectAs(page)));
    auto unlocked=[](Obj item) {
        auto flags=item.getKey("/F");
        return flags.isNull() || (flags.isInteger() && !(flags.getIntValue() & (1|2|32|64|128|512)));
    };
    check(unlocked(target));
    auto popup=target.getKey("/Popup");
    auto isPopup=[&](Obj item) { return !popup.isNull() && item.isSameObjectAs(popup); };
    check(popup.isNull() || (popup.isDictionary() && popup.getKey("/Subtype").isNameAndEquals("/Popup") &&
          popup.getKey("/Parent").isSameObjectAs(target) && unlocked(popup)));
    auto kept=Obj::newArray();
    size_t count=0;
    bool sawPopup=false;
    for (size_t i=0;i<pages.size();++i) {
        auto annotations=pages.at(i).getObjectHandle().getKey("/Annots");
        if (annotations.isNull()) continue;
        check(annotations.isArray());
        for (auto item:annotations.aitems()) {
            check(++count<=1000000 && item.isDictionary());
            auto reply=item.getKey("/IRT"),parent=item.getKey("/Parent");
            check(!reply.isSameObjectAs(target) && !isPopup(reply));
            if (item.isSameObjectAs(target)) { check(i==index); continue; }
            if (isPopup(item)) { check(i==index && !sawPopup); sawPopup=true; continue; }
            check(!parent.isSameObjectAs(target) && !isPopup(parent) && !isPopup(item.getKey("/Popup")));
            if (i==index) kept.appendItem(item);
        }
    }
    if (action=="delete") {
        page.replaceKey("/Annots",kept);
    } else {
        std::time_t now=std::time(nullptr);
        std::tm utc {};
        char date[32] {};
        check(gmtime_r(&now,&utc) && std::strftime(date,sizeof(date),"D:%Y%m%d%H%M%SZ",&utc));
        target.replaceKey("/M",Obj::newString(date));
        target.removeKey("/T");
        target.removeKey("/RC");
        if (after.empty()) target.removeKey("/Contents");
        else target.replaceKey("/Contents",Obj::newUnicodeString(after));
    }
}
} // namespace review
