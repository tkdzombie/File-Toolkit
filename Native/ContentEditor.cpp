// Changes use a disposable one-page PDF. The ink probe is read-only.
// PDFium is initialized without a script engine. A second pass in Swift checks
// the modified page with an independent renderer before adopting it.
#include <fpdf_edit.h>
#include <fpdf_signature.h>
#include <fpdf_text.h>
#include <cpp/fpdf_scopers.h>
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <sstream>
#include <vector>
#include "ContentParts.hpp"
#include "VisibleInk.hpp"
#include <qpdf/JSON.hh>

namespace {
void require(bool ok) {
    if (!ok) throw std::runtime_error("Unsupported page content");
}
struct Engine {
    Engine() { FPDF_InitLibrary(); }
    ~Engine() { FPDF_DestroyLibrary(); }
};
// Mark names are random per read. Ignore any preexisting marks.
int sourceIndex(FPDF_PAGEOBJECT object,std::string const& prefix) {
    auto count = FPDFPageObj_CountMarks(object);
    require(count >= 0 && count < 256);
    for (int i = count-1; i >= 0; --i) {
        auto mark = FPDFPageObj_GetMark(object,i);
        FPDF_WCHAR buf[128]{};
        unsigned long n = 0;
        if (!FPDFPageObjMark_GetName(mark,buf,sizeof(buf),&n) || n < 4 || n > sizeof(buf) || n % 2) continue;
        std::string name(buf,buf+n/2-1);
        if (name.starts_with(prefix)) return std::stoi(name.substr(prefix.size()));
    }
    return -1;
}
bool editable(FPDF_PAGEOBJECT object) {
    int type = FPDFPageObj_GetType(object);
    if (type == FPDF_PAGEOBJ_IMAGE) return true;
    if (type != FPDF_PAGEOBJ_TEXT) return false;
    auto mode = FPDFTextObj_GetTextRenderMode(object);
    return mode >= FPDF_TEXTRENDERMODE_FILL && mode <= FPDF_TEXTRENDERMODE_FILL_STROKE;
}
void list(FPDF_PAGE page,std::string const& prefix,content::Parts const& parts) {
    ScopedFPDFTextPage layer(FPDFText_LoadPage(page));
    int count = FPDFPage_CountObjects(page);
    require(layer && count >= 0 && count <= 100000);
    std::cout << std::setprecision(10) << '[';
    unsigned int printed = 0;
    size_t bytes = 0;
    for (int i = 0; i < count; ++i) {
        auto object = FPDFPage_GetObject(page,i);
        if (!object || !editable(object)) continue;
        int tag = sourceIndex(object,prefix);
        if (tag < 0) continue;
        auto const& part = parts.parts.at(tag);
        if (part.hidden) continue;
        require(part.image == (FPDFPageObj_GetType(object) == FPDF_PAGEOBJ_IMAGE));
        float l,b,r,t;
        FS_MATRIX m;
        if (!FPDFPageObj_GetBounds(object,&l,&b,&r,&t) || !FPDFPageObj_GetMatrix(object,&m)) continue;
        if (l >= r || b >= t || !std::isfinite(l+b+r+t+m.a+m.b+m.c+m.d+m.e+m.f)) continue;
        unsigned red=0,green=0,blue=0,alpha=255;
        std::vector<FPDF_WCHAR> text;
        std::string name;
        if (FPDFPageObj_GetType(object) == FPDF_PAGEOBJ_TEXT) {
            if (part.alternative.empty()) {
                auto n = FPDFTextObj_GetText(object,layer.get(),nullptr,0);
                if (n < 4 || n % 2 || n > 16384) continue;
                bytes += n;
                require(bytes <= 2000000);
                text.resize(n/2);
                if (FPDFTextObj_GetText(object,layer.get(),text.data(),n) != n) continue;
                text.pop_back();
            }
            if (FPDFPageObj_GetFillColor(object,&red,&green,&blue,&alpha) && !alpha) continue;
            auto font = FPDFTextObj_GetFont(object);
            char buf[256]{};
            size_t length = font ? FPDFFont_GetBaseFontName(font,buf,sizeof(buf)) : 0;
            if (length > 1 && length <= sizeof(buf) &&
                std::all_of(buf,buf+length-1,[](unsigned char c){return c >= 32 && c < 127;}))
                name = std::string(buf,length-1);
        }
        require(printed < 20000);
        if (printed++) std::cout << ',';
        std::cout << "{\"id\":" << tag << ",\"movable\":" << (part.movable ? "true":"false")
                  << ",\"l\":" << l << ",\"b\":" << b << ",\"r\":" << r
                  << ",\"t\":" << t << ",\"a\":" << m.a << ",\"s\":" << m.b;
        if (part.image) {
            auto const& key = part.imageName;
            if (key.size() > 1 && key.size() <= 255 &&
                std::all_of(key.begin(),key.end(),[](unsigned char c){ return c >= 32 && c < 127; }))
                std::cout << ",\"image\":" << std::quoted(key) << ",\"c\":" << m.c << ",\"d\":" << m.d;
        } else {
            float fontSize=0;
            double em=FPDFTextObj_GetFontSize(object,&fontSize) ? fontSize*std::hypot(double(m.c),double(m.d)) : 0;
            if (!std::isfinite(em) || em <= 0 || em > 14400) em=0;
            std::cout << ",\"em\":" << em << ",\"x\":" << m.e << ",\"y\":" << m.f
                      << ",\"font\":" << std::quoted(name) << ",\"rgb\":[" << red << ',' << green << ','
                      << blue << ',' << alpha << "],\"text\":";
            if (!part.alternative.empty()) std::cout << JSON::makeString(part.alternative).unparse();
            else {
                std::cout << '"' << std::hex << std::setfill('0');
                for (auto unit : text) std::cout << "\\u" << std::setw(4) << unit;
                std::cout << std::dec << '"';
            }
        }
        std::cout << '}';
    }
    std::cout << "]\n";
}

void inspect(QPDF& pdf, content::Page& page, content::Parts const& parts) {
    std::string prefix = "FT" + std::to_string(arc4random()) + "_";
    content::replaceContents(pdf,page,parts.tagged(prefix));
    QPDFWriter writer(pdf);
    writer.setOutputMemory();
    writer.write();
    auto bytes = writer.getBufferSharedPointer();
    Engine sdk;
    ScopedFPDFDocument view(FPDF_LoadMemDocument64(bytes->getBuffer(),bytes->getSize(),nullptr));
    require(view && FPDF_GetPageCount(view.get()) == 1 && FPDF_GetSignatureCount(view.get()) == 0);
    ScopedFPDFPage visible(FPDF_LoadPage(view.get(),0));
    require(visible != nullptr);
    list(visible.get(),prefix,parts);
}
double number(char const* argument) {
    double result = std::stod(argument);
    require(std::isfinite(result) && std::abs(result) < 10000000);
    return result;
}
}

int main(int argc, char** argv) {
    try {
        require(argc >= 3);
        QPDF pdf, extra;
        pdf.processFile(argv[2]);
        require(!pdf.isEncrypted() && pdf.allowExtractAll() && pdf.allowModifyAll());
        if (argc == 5 && std::string(argv[1])=="ink") {
            Engine sdk;
            auto index=[](std::string const& value) {
                require(!value.empty() && value.size()<=8 && value.find_first_not_of("0123456789")==std::string::npos);
                return std::stoi(value);
            };
            ink::mask(argv[2],index(argv[3]),index(argv[4]));
            return 0;
        }
        auto pages = QPDFPageDocumentHelper(pdf).getAllPages();
        require(pages.size() == 1);
        auto& page = pages[0];
        content::Parts parts(page);
        std::string operation(argv[1]);
        if (operation == "list" && argc == 3) {
            inspect(pdf,page,parts);
            return 0;
        }
        require(argc >= 5);
        std::string request(argv[3]);
        require(!request.empty() && request.size() <= 60000 && request.back()!=';');
        std::istringstream selected(request);
        std::vector<std::vector<size_t>> groups;
        std::string section;
        size_t next = 0;
        while (std::getline(selected,section,';')) {
            require(!section.empty() && section.back()!=',' && groups.size()<256);
            std::vector<size_t> indices;
            std::istringstream stream(section);
            std::string token;
            while (std::getline(stream,token,',')) {
                require(!token.empty() && token.size()<=8 &&
                        token.find_first_not_of("0123456789")==std::string::npos);
                auto id = std::stoul(token);
                require(id>=next && indices.size()<512 && id<parts.parts.size() && !parts.parts[id].hidden);
                if (operation=="batch") require(!parts.parts[id].image);
                next = id+1;
                indices.push_back(id);
            }
            require(!indices.empty());
            groups.push_back(std::move(indices));
        }
        require(!groups.empty() && (operation=="batch" || groups.size()==1));
        if ((operation=="replace" || operation=="batch") && argc==6) {
            extra.processFile(argv[5]);
            require(!extra.isEncrypted());
            auto overlays = QPDFPageDocumentHelper(extra).getAllPages();
            require(overlays.size()==groups.size());
            std::vector<std::string> paint;
            size_t total=0;
            for (auto& overlay: overlays) {
                paint.push_back(content::importPaint(pdf,page,extra,overlay));
                total+=paint.back().size();
                require(total<64000000);
            }
            parts.replace(groups,paint);
        } else {
            auto& indices = groups[0];
            // Earlier byte ranges stay unchanged when editing back-to-front.
            std::reverse(indices.begin(),indices.end());
            if (operation=="transform" && argc==11) {
                QPDFMatrix matrix(number(argv[5]),number(argv[6]),number(argv[7]),
                                  number(argv[8]),number(argv[9]),number(argv[10]));
                for (auto id: indices) parts.transform(id,matrix);
            } else {
                require(operation=="erase" && argc==5);
                for (auto id: indices) parts.erase(id);
            }
        }
        content::replaceContents(pdf,page,parts.raw);
        page.removeUnreferencedResources();
        QPDFWriter writer(pdf,argv[4]);
        writer.setObjectStreamMode(qpdf_o_generate);
        writer.write();
    } catch (std::exception const& error) {
        std::cerr << error.what() << '\n';
        return 2;
    }
    return 0;
}
