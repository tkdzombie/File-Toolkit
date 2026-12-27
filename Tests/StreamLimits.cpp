#include "BoundedStream.hpp"
#include <qpdf/QPDF.hh>
#include <iostream>
#include <stdexcept>

// Exercise the boundary with small streams so that no large allocation is
// needed to verify the same logic used for form, page and font limits.
int main() {
    QPDF pdf;
    pdf.emptyPDF();
    auto text=std::string("Q 1 0 0 1 0 0 cm\n/Photo Do\nq\n");
    auto raw=pdf.newStream(text);
    auto decoded=streams::read(raw,text.size());
    if (!decoded || *decoded!=text || streams::read(raw,text.size()-1)) return 1;
    auto hex=pdf.newStream("51 20 71 0a 00 51>");
    hex.getDict().replaceKey("/Filter",QPDFObjectHandle::newName("/ASCIIHexDecode"));
    decoded=streams::read(hex,6);
    if (!decoded || *decoded!=std::string("Q q\n\0Q",6) || streams::read(hex,5)) return 1;
    auto empty=pdf.newStream("");
    if (streams::read(empty,0)!=std::optional<std::string>("")) return 1;
    auto unavailable=pdf.newStream("opaque");
    unavailable.getDict().replaceKey("/Filter",QPDFObjectHandle::newName("/Unknown"));
    if (streams::read(unavailable,20)) return 1;
    auto longer=pdf.newStream(std::string(96000,' '));
    if (streams::read(longer,95000)) return 1;
    if (streams::read(raw,90)!=text) return 1;
    std::cout<<"OK  bounded raw and decoded streams, exact limit, binary bytes and unsupported filters\n";
}
