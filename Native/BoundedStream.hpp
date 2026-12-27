#pragma once
#include <qpdf/Pl_Function.hh>
#include <qpdf/QPDFObjectHandle.hh>
#include <optional>
#include <stdexcept>
#include <string>

// Bound the *decoded* byte count as the data arrives. Asking qpdf for an
// entire Buffer and checking its length afterwards allocates it twice.
namespace streams {
inline std::optional<std::string> read(QPDFObjectHandle stream,size_t maximum) {
    if (!stream.isStream()) return std::nullopt;
    std::string result;
    bool overflow=false;
    Pl_Function sink("limited decoded data",nullptr,[&](unsigned char const* p,size_t length) {
        if (overflow || length>maximum-result.size()) {
            overflow=true;
            throw std::runtime_error("Decoded PDF stream exceeds size limit");
        }
        if (length) result.append(reinterpret_cast<char const*>(p),length);
    });
    bool filtered=false;
    try {
        if (!stream.pipeStreamData(&sink,&filtered,0,qpdf_dl_generalized,true) || !filtered || overflow)
            return std::nullopt;
    } catch (std::runtime_error const&) { return std::nullopt; }
    return result;
}
}
