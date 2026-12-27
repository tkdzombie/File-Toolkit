#pragma once
#include <qpdf/QPDF.hh>
#include <qpdf/QPDFPageDocumentHelper.hh>
#include <cmath>
#include <string>
#include <istream>
#include <stdexcept>
#include <vector>

// Never interpolate plan strings as PDF syntax. Only explicit local page
// destinations are created. Named targets have already been resolved.
namespace outline {
using Object=QPDFObjectHandle;
using Page=QPDFPageObjectHelper;
inline void require(bool ok) {
    if (!ok) throw std::runtime_error("Invalid bookmark tree");
}

inline Object target(std::istream& plan, Page const& page, std::string const& mode) {
    auto dest=Object::newArray();
    dest.appendItem(page.getObjectHandle());
    if (mode=="-") {
        dest.appendItem(Object::newName("/Fit"));
        return dest;
    }
    int count=0;
    if (mode=="Fit" || mode=="FitB") count=0;
    else if (mode=="FitH" || mode=="FitBH" || mode=="FitV" || mode=="FitBV") count=1;
    else if (mode=="XYZ") count=3;
    else if (mode=="FitR") count=4;
    else require(false);
    dest.appendItem(Object::newName("/"+mode));
    double values[4]={};
    for (int i=0;i<count;++i) {
        std::string field;
        plan>>field;
        require(plan.good() && field.size()<=48);
        if (field=="~") {
            require(mode!="FitR");
            dest.appendItem(Object::newNull());
        } else {
            size_t last=0;
            auto x=std::stod(field,&last);
            require(last==field.size() && std::abs(x)<=1e9 && (mode!="XYZ" || i!=2 || x>=0));
            values[i]=x;
            dest.appendItem(Object::newReal(x,9));
        }
    }
    if (mode=="FitR") require(values[0]<values[2] && values[1]<values[3]);
    return dest;
}

struct Branch {
    Object item;
    size_t parent;
    bool open;
    bool folder;
    int visible=0;
};

inline std::vector<Object> write(QPDF& pdf,std::istream& plan,std::vector<Page> const& pages) {
    size_t n=0;
    plan>>n;
    require(plan.good() && n<=100000 && plan.get()=='\n');
    std::vector<Object> targets;
    auto catalog=pdf.getRoot();
    if (!n) {
        catalog.removeKey("/Outlines");
        if (catalog.getKey("/PageMode").isNameAndEquals("/UseOutlines")) catalog.removeKey("/PageMode");
        return targets;
    }
    auto root=pdf.makeIndirectObject(Object::newDictionary());
    root.replaceKey("/Type",Object::newName("/Outlines"));
    std::vector<Branch> rows{{root,0,true,false}};
    std::vector<size_t> stack{0};
    size_t total=0;
    for (size_t i=0;i<n;++i) {
        size_t index=0,depth=0,flags=0,length=0;
        int open=0,color=0;
        plan>>index>>depth>>open>>flags>>color;
        require(plan.good() && index<pages.size() && depth<stack.size() && depth<32 &&
                (open==0 || open==1) && flags<=3 && (color==0 || color==3));
        auto item=pdf.makeIndirectObject(Object::newDictionary());
        if (flags) item.replaceKey("/F",Object::newInteger(flags));
        if (color) {
            auto rgb=Object::newArray();
            for (int k=0;k<3;++k) {
                double x=0;
                plan>>x;
                require(plan.good() && x>=0 && x<=1);
                rgb.appendItem(Object::newReal(x,9));
            }
            item.replaceKey("/C",rgb);
        }
        std::string mode;
        plan>>mode;
        targets.emplace_back(target(plan,pages.at(index),mode));
        if (mode!="-") item.replaceKey("/Dest",targets.back());
        plan>>length;
        require(plan.good() && length && length<=1024 && plan.get()=='\n');
        total+=length;
        require(total<=32*1024*1024);
        std::string title(length,'\0');
        plan.read(title.data(),static_cast<std::streamsize>(length));
        require(plan.good() && plan.get()=='\n');
        for (unsigned char c:title) require(c>=32 && c!=127);
        item.replaceKey("/Title",Object::newUnicodeString(title));
        stack.resize(depth+1);
        auto parent=rows.at(stack.back()).item;
        item.replaceKey("/Parent",parent);
        auto previous=parent.getKey("/Last");
        if (previous.isNull()) parent.replaceKey("/First",item);
        else {
            item.replaceKey("/Prev",previous);
            previous.replaceKey("/Next",item);
        }
        parent.replaceKey("/Last",item);
        rows.push_back({item,stack.back(),open==1,mode=="-"});
        stack.push_back(rows.size()-1);
    }
    // /Count includes the descendants which would be visible if this
    // branch opened. A closed child's own descendants do not count.
    for (size_t i=rows.size()-1;i>0;--i) {
        auto& row=rows[i];
        require(!row.folder || row.visible>0);
        if (row.visible) row.item.replaceKey("/Count",Object::newInteger(row.open?row.visible:-row.visible));
        rows[row.parent].visible+=1+(row.open?row.visible:0);
    }
    root.replaceKey("/Count",Object::newInteger(rows[0].visible));
    catalog.replaceKey("/Outlines",root);
    catalog.replaceKey("/PageMode",Object::newName("/UseOutlines"));
    return targets;
}
}
