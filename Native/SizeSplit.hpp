#pragma once

#include <qpdf/Pipeline.hh>
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFAcroFormDocumentHelper.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <qpdf/QPDFWriter.hh>
#include <algorithm>
#include <charconv>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <string_view>
#include <vector>

// Count the bytes qpdf actually writes, including its trailer. Never materialize
// an unbounded candidate in memory or write past the caller's per-file budget.
namespace SizeSplit {
namespace fs = std::filesystem;
class Sink final : public Pipeline {
  public:
    Sink(fs::path const& path, std::uint64_t budget):
        Pipeline("limited output", nullptr), limit(budget) {
        output.exceptions(std::ios::failbit | std::ios::badbit);
        output.open(path, std::ios::out | std::ios::binary | std::ios::trunc);
    }
    void write(unsigned char const* data, size_t length) override {
        if (UINT64_MAX - count < length) throw std::overflow_error("PDF output size");
        count += length;
        if (count <= limit && length != 0) {
            output.write(reinterpret_cast<char const*>(data), static_cast<std::streamsize>(length));
        }
    }
    void finish() override { output.flush(); }
    std::uint64_t close() { output.close(); return count; }
  private:
    std::ofstream output;
    std::uint64_t count = 0;
    std::uint64_t const limit;
};

class Document {
  public:
    Document(QPDF& pdf, fs::path folder, std::uint64_t budget):
        pages(QPDFPageDocumentHelper::get(pdf).getAllPages()),
        fields(QPDFAcroFormDocumentHelper::get(pdf)),
        directory(std::move(folder)), limit(budget) {
        if (pages.empty() || !fs::create_directory(directory)) {
            throw std::runtime_error("Expected nonempty source and new private folder");
        }
    }
    void split(std::uintmax_t sourceBytes) {
        auto trial = directory / "trial.pdf";
        size_t start = 0;
        size_t guess = std::max<size_t>(1,static_cast<size_t>(
            static_cast<long double>(pages.size()) * limit / std::max<std::uintmax_t>(sourceBytes,limit)));
        while (start < pages.size()) {
            auto dest = directory / (std::to_string(start) + ".pdf");
            size_t remaining = pages.size() - start;
            size_t lo = 0, hi = remaining + 1;
            size_t count = std::min(remaining,guess);
            std::uint64_t accepted = 0;
            while (lo+1 < hi) {
                auto bytes = measure(start,count,trial);
                if (bytes <= limit) {
                    // Keep these exact bytes. A later rewrite might produce
                    // a different file size at the boundary.
                    fs::rename(trial,dest);
                    lo = count;
                    accepted = bytes;
                } else {
                    fs::remove(trial);
                    hi = count;
                    if (count == 1) {
                        std::cout << "large " << start << " " << bytes << "\n";
                        return;
                    }
                }
                count = hi == remaining+1 ? std::min(remaining,lo*2) : lo+(hi-lo)/2;
            }
            if (lo == 0 || accepted == 0) throw std::runtime_error("Invalid PDF split plan");
            std::cout << start << " " << lo << " " << accepted << "\n";
            start += lo;
            guess = lo;
        }
    }
  private:
    std::vector<QPDFPageObjectHelper> pages;
    QPDFAcroFormDocumentHelper& fields;
    fs::path const directory;
    std::uint64_t const limit;

    std::uint64_t measure(size_t start, size_t count, fs::path const& path) {
        QPDF result;
        result.emptyPDF();
        auto& tree = QPDFPageDocumentHelper::get(result);
        for (size_t i=0; i<count; ++i) tree.addPage(pages.at(start+i),false);
        auto inserted = tree.getAllPages();
        if (inserted.size() != count) throw std::runtime_error("Incomplete PDF split");
        for (size_t i=0; i<count; ++i) {
            auto page = pages.at(start+i).getObjectHandle();
            if (page.hasKey("/Annots")) {
                QPDFAcroFormDocumentHelper::get(result).fixCopiedAnnotations(
                    inserted.at(i).getObjectHandle(),page,fields);
            }
        }
        Sink sink(path,limit);
        {
            QPDFWriter writer(result);
            writer.setOutputPipeline(&sink);
            writer.setObjectStreamMode(qpdf_o_generate);
            writer.setDecodeLevel(qpdf_dl_none);
            writer.write();
        }
        return sink.close();
    }
};

inline void run(QPDF& source, char const* input, std::string_view value, char const* output) {
    std::uint64_t budget = 0;
    auto end = value.data() + value.size();
    auto parse = std::from_chars(value.data(),end,budget);
    if (parse.ec != std::errc{} || parse.ptr != end || budget == 0 || budget > 1'000'000'000) {
        throw std::runtime_error("Invalid split budget");
    }
    Document(source,output,budget).split(fs::file_size(input));
}
}
