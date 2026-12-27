#pragma once
#include <fpdf_edit.h>
#include <cpp/fpdf_scopers.h>
#include <algorithm>
#include <cmath>
#include <iostream>
#include <stdexcept>
#include <vector>

// A read-only pixel proof. Suppress in-memory text objects, including those
// inside forms, and render with all noninteractive annotations in both passes.
// Only binary coverage leaves the process. The input is never rewritten.
namespace ink {
inline void check(bool condition) {
    if (!condition) throw std::runtime_error("Cannot verify visible text");
}
inline void hide(FPDF_PAGEOBJECT object,int depth,int& remaining) {
    check(object && depth<=32 && --remaining>=0);
    const int type=FPDFPageObj_GetType(object);
    if (type==FPDF_PAGEOBJ_TEXT) check(FPDFPageObj_SetIsActive(object,0));
    else if (type==FPDF_PAGEOBJ_FORM) {
        int count=FPDFFormObj_CountObjects(object);
        check(count>=0 && count<=remaining);
        for (int i=0;i<count;++i) hide(FPDFFormObj_GetObject(object,i),depth+1,remaining);
    }
}
inline void mask(const char* path,int pageIndex,int turns) {
    ScopedFPDFDocument doc(FPDF_LoadDocument(path,nullptr));
    check(doc && pageIndex>=0 && pageIndex<FPDF_GetPageCount(doc.get()) && turns>=0 && turns<=3);
    ScopedFPDFPage page(FPDF_LoadPage(doc.get(),pageIndex));
    check(page!=nullptr);
    double x=FPDF_GetPageWidthF(page.get()), y=FPDF_GetPageHeightF(page.get());
    check(std::isfinite(x+y) && x>0 && y>0 && std::max(x,y)<=1e8);
    if (turns%2) std::swap(x,y);
    double scale=std::min(6.0,2304/std::max(x,y));
    int w=std::max(1,int(std::round(x*scale))),h=std::max(1,int(std::round(y*scale)));
    auto render=[&](std::vector<unsigned char>& pixels) {
        pixels.assign(w*h*4,255);
        ScopedFPDFBitmap bitmap(FPDFBitmap_CreateEx(w,h,FPDFBitmap_BGRx,pixels.data(),w*4));
        check(bitmap!=nullptr);
        FPDF_RenderPageBitmap(bitmap.get(),page.get(),0,0,w,h,turns,FPDF_ANNOT);
    };
    std::vector<unsigned char> before,after;
    render(before);
    int remaining=300000;
    int count=FPDFPage_CountObjects(page.get());
    check(count>=0 && count<=remaining);
    for (int i=0;i<count;++i) hide(FPDFPage_GetObject(page.get(),i),0,remaining);
    render(after);
    std::vector<char> data(w*h,0);
    for (int i=0;i<w*h;++i) {
        for (int c=0;c<3;++c) {
            auto offset=i*4+c;
            if (std::abs(int(before[offset])-int(after[offset]))>=24) {
                data[i]=1;
                break;
            }
        }
    }
    std::cout << w << " " << h << '\n';
    std::cout.write(data.data(),data.size());
    check(std::cout.good());
}
} // namespace ink
