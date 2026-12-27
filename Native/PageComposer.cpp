// Builds vector page layouts without remapping the source document's fonts.
// The helper receives local paths and typed plans produced by Swift.
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFAcroFormDocumentHelper.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFPageObjectHelper.hh>
#include <qpdf/QPDFWriter.hh>
#include <cmath>
#include <ctime>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <unordered_map>
#include <vector>
#include "QuartzText.hpp"
#include "ImageIndex.hpp"
#include "SizeSplit.hpp"
#include "Review.hpp"

using Object = QPDFObjectHandle;
using Page = QPDFPageObjectHelper;
using Rectangle = Object::Rectangle;

namespace {
void require(bool valid) {
    if (!valid) throw std::runtime_error("Invalid page layout");
}
void openSource(QPDF& pdf, char const* path) {
    pdf.processFile(path);
    require(!pdf.isEncrypted() && pdf.allowExtractAll() && pdf.allowModifyAssembly());
}
void save(QPDF& pdf, char const* path) {
    QPDFWriter writer(pdf, path);
    writer.setObjectStreamMode(qpdf_o_generate);
    writer.write();
}
void cleanDocument(char const* input, char const* output) {
    QPDF pdf;
    openSource(pdf, input);
    auto trailer = pdf.getTrailer();
    auto catalog = pdf.getRoot();
    trailer.removeKey("/Info");
    catalog.removeKey("/Metadata");
    // PDF 1.7 table 10.2 requires ModDate when PieceInfo is present.
    // Preserve the application's private data and use the new copy's UTC
    // creation instant, never the original file's modification history.
    if (catalog.hasKey("/PieceInfo")) {
        std::time_t now = std::time(nullptr);
        std::tm utc {};
        char date[32] {};
        require(gmtime_r(&now, &utc) != nullptr);
        require(std::strftime(date, sizeof(date), "D:%Y%m%d%H%M%SZ", &utc) != 0);
        auto info = Object::newDictionary();
        info.replaceKey("/ModDate", Object::newString(date));
        trailer.replaceKey("/Info", pdf.makeIndirectObject(info));
    }
    save(pdf, output);
}
void normalizeFonts(char const* input, char const* plan, char const* output) {
    QPDF pdf;
    openSource(pdf,input);
    std::ifstream data(plan);
    quartz::Map aliases;
    unsigned key, value;
    while (data >> key) {
        data >> value;
        require(!data.fail() && key >= 0x2E80 && key <= 0x2FD5 && value <= 0xffff);
        aliases[key] = value;
    }
    require(data.eof() && !aliases.empty());
    quartz::normalize(pdf,aliases);
    save(pdf,output);
}
void writeChapters(char const* input, char const* plan, char const* output) {
    QPDF pdf;
    openSource(pdf,input);
    auto pages = QPDFPageDocumentHelper::get(pdf).getAllPages();
    auto root = pdf.makeIndirectObject(Object::newDictionary());
    root.replaceKey("/Type",Object::newName("/Outlines"));
    std::ifstream stream(plan);
    size_t index = 0, count = 0;
    Object prev = Object::newNull();
    while (stream >> index) {
        std::string text;
        require(stream.get() == ' ' && bool(std::getline(stream,text)));
        require(!text.empty() && text.size() <= 8192 && index < pages.size() && count < pages.size());
        auto item = pdf.makeIndirectObject(Object::newDictionary());
        auto dest = Object::newArray();
        dest.appendItem(pages.at(index).getObjectHandle());
        dest.appendItem(Object::newName("/Fit"));
        item.replaceKey("/Dest",dest);
        item.replaceKey("/Title",Object::newUnicodeString(text));
        item.replaceKey("/Parent",root);
        if (prev.isNull()) root.replaceKey("/First",item);
        else { prev.replaceKey("/Next",item); item.replaceKey("/Prev",prev); }
        prev = item;
        ++count;
    }
    require(stream.eof());
    if (!count) {
        pdf.getRoot().removeKey("/Outlines");
        if (pdf.getRoot().getKey("/PageMode").isNameAndEquals("/UseOutlines")) pdf.getRoot().removeKey("/PageMode");
        save(pdf,output);
        return;
    }
    root.replaceKey("/Last",prev);
    root.replaceKey("/Count",Object::newInteger(count));
    pdf.getRoot().replaceKey("/Outlines",root);
    pdf.getRoot().replaceKey("/PageMode",Object::newName("/UseOutlines"));
    save(pdf,output);
}
// Keep the field tree and button state dictionaries from the original. PDFKit
// can replace a radio widget's state dictionary with a single appearance stream.
// Use its font-aware appearance only for the edited text and choice widgets.
void fillForm(char const* input, char const* painted, char const* plan, char const* output) {
    QPDF pdf, changed;
    openSource(pdf,input);
    openSource(changed,painted);
    require(pdf.allowModifyForm());
    auto& fields = QPDFAcroFormDocumentHelper::get(pdf);
    auto& edits = QPDFAcroFormDocumentHelper::get(changed);
    auto pages = QPDFPageDocumentHelper::get(pdf).getAllPages();
    auto rendered = QPDFPageDocumentHelper::get(changed).getAllPages();
    require(pages.size() == rendered.size() && fields.hasAcroForm());
    std::ifstream stream(plan);
    size_t p, index, count = 0;
    int state;
    std::vector<QPDFAnnotationObjectHelper> widgets, paintedWidgets;
    size_t active = pages.size();
    while (stream >> p) {
        stream >> index >> state;
        require(!stream.fail() && p < pages.size() && state >= -1 && state <= 1);
        if (active != p) {
            widgets = fields.getWidgetAnnotationsForPage(pages.at(p));
            paintedWidgets = edits.getWidgetAnnotationsForPage(rendered.at(p));
            active = p;
        }
        auto& annot = widgets.at(index);
        auto field = fields.getFieldForAnnotation(annot);
        require(!field.isNull() && (field.getFlags() & 1) == 0);
        if (state == -1) {
            require(field.isChoice() || (field.isText() && (field.getFlags() & 8192) == 0));
            auto& newAnnotation = paintedWidgets.at(index);
            auto newField = edits.getFieldForAnnotation(newAnnotation);
            require(!newField.isNull() && newField.getFieldType() == field.getFieldType() &&
                    newField.getFullyQualifiedName() == field.getFullyQualifiedName());
            auto appearance = newAnnotation.getAppearanceStream("/N");
            require(appearance.isStream() && appearance.isIndirect());
            auto dictionary = Object::newDictionary();
            dictionary.replaceKey("/N",pdf.copyForeignObject(appearance));
            annot.getObjectHandle().replaceKey("/AP",dictionary);
            if (field.isChoice()) field.getObjectHandle().removeKey("/I");
            field.setV(newField.getValueAsString(),false);
        } else {
            require(field.isCheckbox() || field.isRadioButton());
            auto normal = annot.getAppearanceDictionary().getKey("/N");
            require(normal.isDictionary());
            std::string key = "/Off";
            if (state) {
                for (auto const& name : normal.getKeys()) {
                    if (name == "/Off") continue;
                    require(key == "/Off" && normal.getKey(name).isStream());
                    key = name;
                }
                require(key != "/Off");
            }
            annot.getObjectHandle().replaceKey("/AS",Object::newName(key));
            if (state || field.isCheckbox()) field.setV(Object::newName(key),false);
        }
        ++count;
    }
    require(stream.eof() && count);
    save(pdf,output);
}
void cropBoxes(char const* input, char const* plan, char const* output) {
    QPDF pdf;
    openSource(pdf, input);
    auto pages = QPDFPageDocumentHelper::get(pdf).getAllPages();
    std::ifstream file(plan);
    size_t index;
    double x, y, right, top;
    size_t changes = 0;
    while (file >> index) {
        file >> x >> y >> right >> top;
        require(!file.fail() && index < pages.size() && x < right && y < top &&
                std::isfinite(x+y+right+top));
        auto box = Object::newArray(Rectangle(x, y, right, top));
        auto page = pages.at(index).getObjectHandle();
        page.replaceKey("/CropBox", box);
        page.replaceKey("/TrimBox", box);
        ++changes;
    }
    require(file.eof() && changes);
    save(pdf, output);
}
void compose(char const* input, char const* plan, char const* output) {
    QPDF source, result;
    openSource(source, input);
    auto& inputPages = QPDFPageDocumentHelper::get(source);
    inputPages.flattenAnnotations();
    auto pages = inputPages.getAllPages();
    result.emptyPDF();
    auto& destination = QPDFPageDocumentHelper::get(result);
    std::unordered_map<size_t, Object> forms;
    std::ifstream numbers(plan);
    size_t sides = 0;
    numbers >> sides;
    require(numbers.good() && sides && sides <= 1000000);
    for (size_t side = 0; side < sides; ++side) {
        double width = 0, height = 0;
        size_t count = 0;
        numbers >> width >> height >> count;
        require(numbers.good() && width > 0 && width <= 14400.01 && height > 0 && height <= 14400.01 && count <= pages.size());
        auto dict = Object::newDictionary();
        dict.replaceKey("/Type", Object::newName("/Page"));
        dict.replaceKey("/MediaBox", Object::newArray(Rectangle(0, 0, width, height)));
        auto resources = Object::newDictionary();
        auto objects = Object::newDictionary();
        resources.replaceKey("/XObject", objects);
        dict.replaceKey("/Resources", resources);
        Page page(result.makeIndirectObject(dict));
        std::ostringstream body;
        body << std::fixed << std::setprecision(6);
        for (size_t slot = 0; slot < count; ++slot) {
            size_t index = 0;
            double x = 0, y = 0, w = 0, h = 0;
            bool border = false;
            numbers >> index >> x >> y >> w >> h >> border;
            require(!numbers.fail() && index < pages.size() && w > 0 && h > 0 &&
                    x >= -0.01 && y >= -0.01 && x+w <= width+0.01 && y+h <= height+0.01);
            if (!forms.contains(index)) {
                auto& original = pages.at(index);
                original.getObjectHandle().replaceKey("/TrimBox", original.getCropBox());
                forms.emplace(index, result.copyForeignObject(original.getFormXObjectForPage(true)));
            }
            auto form = forms.at(index);
            auto name = "/Cell" + std::to_string(slot);
            objects.replaceKey(name, form);
            auto draw = page.placeFormXObject(form, name, Rectangle(x, y, x+w, y+h), false, true, true);
            require(!draw.empty());
            body << "q\n" << x << " " << y << " " << w << " " << h << " re W n\n" << draw << "\nQ\n";
            if (border) {
                body << "q 0.65 G 0.5 w " << x << " " << y << " " << w << " " << h << " re S Q\n";
            }
        }
        page.getObjectHandle().replaceKey("/Contents", result.newStream(body.str()));
        destination.addPage(page, false);
    }
    save(result, output);
}
}

int main(int argc, char** argv) {
    try {
        if (argc == 3 && std::string(argv[1]) == "images") {
            QPDF pdf;
            openSource(pdf,argv[2]);
            ImageIndex(std::cout).write(pdf);
        } else if (argc == 5 && std::string(argv[1]) == "parts") {
            QPDF source;
            openSource(source,argv[2]);
            SizeSplit::run(source,argv[2],argv[3],argv[4]);
        } else if (argc == 5 && (std::string(argv[1]) == "review" || std::string(argv[1]) == "revise")) {
            QPDF pdf;
            openSource(pdf,argv[2]);
            std::ifstream plan(argv[3],std::ios::binary);
            if (std::string(argv[1]) == "review") review::apply(pdf,plan);
            else review::revise(pdf,plan);
            save(pdf,argv[4]);
        } else if (argc == 4 && std::string(argv[1]) == "clean") cleanDocument(argv[2],argv[3]);
        else if (argc == 4) compose(argv[1], argv[2], argv[3]);
        else if (argc == 6 && std::string(argv[1]) == "form") fillForm(argv[2],argv[3],argv[4],argv[5]);
        else if (argc == 5 && std::string(argv[1]) == "boxes") cropBoxes(argv[2], argv[3], argv[4]);
        else if (argc == 5 && std::string(argv[1]) == "unicode") normalizeFonts(argv[2], argv[3], argv[4]);
        else if (argc == 5 && std::string(argv[1]) == "outline") writeChapters(argv[2],argv[3],argv[4]);
        else return 1;
    } catch (std::exception const& error) {
        std::cerr << error.what() << '\n';
        return 2;
    }
    return 0;
}
