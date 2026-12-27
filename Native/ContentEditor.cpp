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
#include <functional>
#include <iomanip>
#include <iostream>
#include <stdexcept>
#include <string>
#include <sstream>
#include <vector>
#include "ContentPlacements.hpp"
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
void list(FPDF_PAGE page,std::string const& prefix,content::Invocation const& root) {
    ScopedFPDFTextPage layer(FPDFText_LoadPage(page));
    require(layer != nullptr);
    std::cout << std::setprecision(10) << '[';
    unsigned int printed = 0;
    size_t bytes = 0;
    int remaining=120000;
    std::function<void(content::Invocation const&,FPDF_PAGEOBJECT)> walk;
    walk=[&](content::Invocation const& scope,FPDF_PAGEOBJECT parent) {
      int count=parent ? FPDFFormObj_CountObjects(parent) : FPDFPage_CountObjects(page);
      require(count>=0 && count<=remaining);
      remaining-=count;
      for (int i=0;i<count;++i) {
        auto object=parent ? FPDFFormObj_GetObject(parent,i) : FPDFPage_GetObject(page,i);
        if (!object) continue;
        bool form=FPDFPageObj_GetType(object)==FPDF_PAGEOBJ_FORM;
        if (!form && !editable(object)) continue;
        int tag = sourceIndex(object,prefix);
        if (tag < 0) continue;
        if (form) {
            auto child=scope.children.find(tag);
            if (child!=scope.children.end()) walk(*child->second,object);
            continue;
        }
        auto const& part=scope.body.parts.at(tag);
        if (part.hidden) continue;
        require(part.image == (FPDFPageObj_GetType(object) == FPDF_PAGEOBJ_IMAGE));
        float l,b,r,t;
        FS_MATRIX m;
        if (!FPDFPageObj_GetBounds(object,&l,&b,&r,&t) || !FPDFPageObj_GetMatrix(object,&m)) continue;
        if (l >= r || b >= t || !std::isfinite(l+b+r+t+m.a+m.b+m.c+m.d+m.e+m.f)) continue;
        content::Box clip;
        if (scope.bounds) {
            if (part.clip.complex) continue;
            clip=part.clip.constrain(*scope.bounds);
            auto rect=scope.outer.transformRectangle({l,b,r,t});
            if (!content::valid(clip) || !content::valid(rect) || rect.llx<clip.llx-0.01 || rect.lly<clip.lly-0.01 ||
                rect.urx>clip.urx+0.01 || rect.ury>clip.ury+0.01) continue;
            l=rect.llx; b=rect.lly; r=rect.urx; t=rect.ury;
            auto local=scope.outer;
            local.concat({m.a,m.b,m.c,m.d,m.e,m.f});
            m={float(local.a),float(local.b),float(local.c),float(local.d),float(local.e),float(local.f)};
            if (!std::isfinite(l+b+r+t+m.a+m.b+m.c+m.d+m.e+m.f)) continue;
        }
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
        std::cout << "{\"id\":" << scope.ids.at(tag) << ",\"movable\":" << (part.movable ? "true":"false")
                  << ",\"l\":" << l << ",\"b\":" << b << ",\"r\":" << r
                  << ",\"t\":" << t << ",\"a\":" << m.a << ",\"s\":" << m.b;
        if (scope.bounds) {
            std::cout << ",\"container\":" << scope.ids.front()
                      << ",\"clip\":[" << clip.llx << ',' << clip.lly << ',' << clip.urx << ',' << clip.ury << ']';
        }
        if (part.image) {
            auto const& key = part.imageName;
            auto named=[](std::string const& key) {
                return key.size()>1 && key.size()<=255 &&
                    std::all_of(key.begin(),key.end(),[](unsigned char c){return c>=32 && c<127;});
            };
            if (named(key) && std::all_of(scope.path.begin(),scope.path.end(),named)) {
                std::cout << ",\"image\":" << std::quoted(key) << ",\"c\":" << m.c << ",\"d\":" << m.d;
                if (!scope.path.empty()) {
                    std::cout << ",\"path\":[";
                    bool first=true;
                    for (auto const& name:scope.path) {
                        if (!first) std::cout << ',';
                        first=false;
                        std::cout << std::quoted(name);
                    }
                    std::cout << ']';
                }
            }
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
    };
    walk(root,nullptr);
    std::cout << "]\n";
}

void inspect(QPDF& pdf,content::Placements& placements) {
    std::string prefix = "FT" + std::to_string(arc4random()) + "_";
    placements.tag(pdf,prefix);
    QPDFWriter writer(pdf);
    writer.setOutputMemory();
    writer.write();
    auto bytes = writer.getBufferSharedPointer();
    Engine sdk;
    ScopedFPDFDocument view(FPDF_LoadMemDocument64(bytes->getBuffer(),bytes->getSize(),nullptr));
    require(view && FPDF_GetPageCount(view.get()) == 1 && FPDF_GetSignatureCount(view.get()) == 0);
    ScopedFPDFPage visible(FPDF_LoadPage(view.get(),0));
    require(visible != nullptr);
    list(visible.get(),prefix,placements.root);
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
        content::Placements placements(page);
        std::string operation(argv[1]);
        if (operation == "list" && argc == 3) {
            inspect(pdf,placements);
            return 0;
        }
        require(argc >= 5);
        std::string request(argv[3]);
        require(!request.empty() && request.size() <= 60000 && request.back()!=';');
        std::istringstream selected(request);
        struct Selection {
            content::Invocation* owner{};
            std::vector<size_t> indices;
        };
        std::vector<Selection> groups;
        std::string section;
        size_t next = 0;
        while (std::getline(selected,section,';')) {
            require(!section.empty() && section.back()!=',' && groups.size()<256);
            Selection group;
            std::istringstream stream(section);
            std::string token;
            while (std::getline(stream,token,',')) {
                require(!token.empty() && token.size()<=8 &&
                        token.find_first_not_of("0123456789")==std::string::npos);
                auto id = std::stoul(token);
                require(id>=next && group.indices.size()<512 && id<placements.slots.size());
                auto found=placements.slots[id];
                require(found.owner && (!group.owner || group.owner==found.owner));
                group.owner=found.owner;
                auto const& part=found.owner->body.parts.at(found.local);
                require(!part.hidden && (operation!="batch" || !part.image));
                next = id+1;
                group.indices.push_back(found.local);
            }
            require(!group.indices.empty());
            groups.push_back(std::move(group));
        }
        require(!groups.empty() && (operation=="batch" || groups.size()==1));
        if ((operation=="replace" || operation=="batch") && argc==6) {
            extra.processFile(argv[5]);
            require(!extra.isEncrypted());
            auto overlays = QPDFPageDocumentHelper(extra).getAllPages();
            require(overlays.size()==groups.size());
            size_t total=0;
            for (size_t i=0;i<overlays.size();++i) {
                auto& group=groups[i];
                auto& node=*group.owner;
                node.prepare();
                auto paint=content::importPaint(pdf,node.page,extra,overlays[i]);
                total+=paint.size();
                require(total<64000000);
                node.body.edits.push_back(node.body.insertion(group.indices.front(),paint));
                for (auto index:group.indices) node.body.erase(index);
            }
        } else {
            auto& parts=groups[0].owner->body;
            auto const& indices=groups[0].indices;
            if (operation=="transform" && argc==11) {
                QPDFMatrix matrix(number(argv[5]),number(argv[6]),number(argv[7]),
                                  number(argv[8]),number(argv[9]),number(argv[10]));
                for (auto id: indices) parts.transform(id,matrix);
            } else {
                require(operation=="erase" && argc==5);
                for (auto id: indices) parts.erase(id);
            }
        }
        require(placements.root.commit(pdf));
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
