#pragma once
#include <qpdf/QPDFMatrix.hh>
#include <qpdf/QPDFObjectHandle.hh>
#include <algorithm>
#include <cmath>
#include <optional>
#include <string>
#include <vector>

namespace content {
using Box=QPDFObjectHandle::Rectangle;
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

// Clip intersection is in page user space, shared by all levels of the
// invocation. Unrecognised paths can still be rendered, but their contents
// are not safe targets for nested editing.
struct Clip {
    std::optional<Box> area;
    bool complex{};
    bool clipsText{};
    Box constrain(Box value) const {
        return area ? intersection(value,*area) : value;
    }
};

class ClipPath {
    bool active=false;
    bool pending=false;
    bool glyphs=false;
    std::optional<Box> rect;
public:
    void track(std::string const& op,std::vector<QPDFObjectHandle>& args,QPDFMatrix const& ctm,
               Clip& clip) {
        if (op=="re") {
            if (!active && orthogonal(ctm) && args.size()==4 &&
                std::all_of(args.begin(),args.end(),[](auto& arg){return arg.isNumber();})) {
                double x=args[0].getNumericValue(),y=args[1].getNumericValue();
                double x2=x+args[2].getNumericValue(),y2=y+args[3].getNumericValue();
                rect=ctm.transformRectangle({std::min(x,x2),std::min(y,y2),std::max(x,x2),std::max(y,y2)});
            } else rect.reset();
            active=true;
        } else if (op=="m" || op=="l" || op=="c" || op=="v" || op=="y") {
            active=true;
            rect.reset();
        } else if (op=="W" || op=="W*") {
            pending=true;
        } else if (op=="n" || op=="S" || op=="s" || op=="f" || op=="F" || op=="f*" ||
                   op=="B" || op=="B*" || op=="b" || op=="b*") {
            if (pending) {
                if (rect && valid(*rect)) clip.area=clip.constrain(*rect);
                else clip.complex=true;
            }
            active=pending=false;
            rect.reset();
        } else if (op=="Tr") {
            clip.clipsText=args.size()!=1 || !args.front().isNumber() || args.front().getNumericValue()>=4;
        } else if (op=="ET") {
            if (glyphs) clip.complex=true;
            glyphs=false;
        } else if (clip.clipsText && (op=="Tj" || op=="TJ" || op=="'" || op=="\"")) {
            glyphs=true;
        }
    }
};
} // namespace content
