import Foundation

/// Retain actual PowerPoint shapes, charts, notes, transitions and timing.
/// Resolve the layout/master cycle before emitting any part. In particular,
/// a master's layout list must never pull in the other slides of a chapter.
final class SlideAssembly {
    static let main="ppt/presentation.xml"
    static let mime="application/vnd.openxmlformats-officedocument.presentationml."
    private let output=OPCOutput()
    private let root=PartXML("p:presentation",["xmlns:p":SlideParts.ns,"xmlns:r":OfficeWriter.rel])
    private let masters=PartXML("p:sldMasterIdLst")
    private let pages=PartXML("p:sldIdLst")
    private var links=[OfficeLink]()
    private var sources=0,layouts=0,nextDesign=2_147_483_648
    private var dimensions=(0,0)
    private var notesMaster:String?
    private var tableStyles:PartXML?
    private var styleData=[String:Data]()
    private let authors=PartXML("p:cmAuthorLst",["xmlns:p":SlideParts.ns])
    private var nextComment=0

    private func link(_ role:String,_ path:String) -> String {
        let id="rId\(links.count+1)"
        links.append(OfficeLink(id,role,OfficeLink.relative(path,to:Self.main)))
        return id
    }
    private func designID() -> String {
        defer { nextDesign+=1 }
        return String(nextDesign)
    }

    private struct Work {
        let path:String
        let destination:String
        let role:String
        let tag:String
    }

    func append(_ doc:SlideParts,indices:[Int]) throws {
        try Task.checkCancellation()
        let source=doc.input
        guard sources<100,!indices.isEmpty,indices.allSatisfy({ doc.slides.indices.contains($0) }),
              Set(indices).count==indices.count,pages.children.count+indices.count<=10_000 else {
            throw DeskError("请选择不重复的幻灯片，合并后最多 10,000 页。")
        }
        sources+=1
        let assets=OfficeResources(source,output:output,ordinal:sources)
        if sources==1 {
            dimensions=(doc.width,doc.height)
            try defaults(doc,assets:assets)
        } else if dimensions != (doc.width,doc.height) {
            throw DeskError("“\(source.file.lastPathComponent)”的幻灯片尺寸不同。请先统一页面大小，或用「合并整理」输出 PDF。")
        }
        try tables(source)
        var tasks=[Work](),paths=[String:String](),usedLayouts=[String:Set<String>]()
        let invalid=DeskError("幻灯片的版式、母版或备注引用不完整。")
        func reserve(_ path:String,_ destination:String,_ role:String,_ tag:String) throws {
            guard paths[path]==nil,path.hasPrefix("ppt/") else { throw invalid }
            paths[path]=destination
            tasks.append(Work(path:path,destination:destination,role:role,tag:tag))
        }
        var originalAuthors=[String:PartXML]()
        if let path=try source.path("commentAuthors") {
            let people=try source.xml(path,expect:"p:cmAuthorLst")
            for person in people.elements("p:cmAuthor") {
                guard let key=person["id"],originalAuthors[key]==nil else { throw invalid }
                originalAuthors[key]=person
            }
        }
        var newAuthors=[String:PartXML]()
        for index in indices {
            try Task.checkCancellation()
            let path=doc.slides[index]
            let n=pages.children.count+1
            let target="ppt/slides/slide\(n).xml"
            try reserve(path,target,"slide","p:sld")
            let attrs=["id":String(n+255),"r:id":link("slide",target)]
            pages.children.append(PartXML("p:sldId",attrs))
            guard let layout=try source.path("slideLayout",from:path),
                  let master=try source.path("slideMaster",from:layout),doc.masters.contains(master) else { throw invalid }
            if paths[master]==nil {
                let next="ppt/slideMasters/slideMaster\(masters.children.count+1).xml"
                try reserve(master,next,"slideMaster","p:sldMaster")
                masters.children.append(PartXML("p:sldMasterId",["id":designID(),"r:id":link("slideMaster",next)]))
            }
            if paths[layout]==nil {
                layouts+=1
                try reserve(layout,"ppt/slideLayouts/slideLayout\(layouts).xml","slideLayout","p:sldLayout")
            }
            usedLayouts[master,default:[]].insert(layout)
            if let notes=try source.path("notesSlide",from:path) {
                guard try source.path("slide",from:notes)==path else { throw invalid }
                try reserve(notes,"ppt/notesSlides/notesSlide\(n).xml","notesSlide","p:notes")
                if let template=try source.path("notesMaster",from:notes) {
                    if let existing=notesMaster { paths[template]=existing }
                    else {
                        let dest="ppt/notesMasters/notesMaster1.xml"
                        try reserve(template,dest,"notesMaster","p:notesMaster")
                        notesMaster=dest
                        let item=PartXML("p:notesMasterId",["r:id":link("notesMaster",dest)])
                        root.insert(PartXML("p:notesMasterIdLst",[:],[item]),before:["p:handoutMasterIdLst","p:sldIdLst"])
                    }
                }
            }
            if let comments=try source.path("comments",from:path) {
                try reserve(comments,"ppt/comments/comment\(n).xml","comments","p:cmLst")
            }
        }
        for task in tasks {
            try Task.checkCancellation()
            try autoreleasepool {
                let xml=try source.xml(task.path,expect:task.tag)
                let original=try source.links(task.path)
                if task.role=="slideMaster" {
                    guard let list=xml.first("p:sldLayoutIdLst"),let selected=usedLayouts[task.path] else { throw invalid }
                    let layoutIDs=try Set(original.filter { $0.role=="slideLayout" }.compactMap { rel in
                        try selected.contains(rel.path(in:task.path)) ? rel.id : nil
                    })
                    list.children.removeAll { !layoutIDs.contains($0["r:id"] ?? "") }
                    guard list.children.count==selected.count else { throw invalid }
                    for entry in list.children { entry["id"]=designID() }
                }
                if task.role=="comments" { try comments(xml,from:originalAuthors,mapped:&newAuthors) }
                try transfer(xml,task:task,links:original,paths:paths,assets:assets)
            }
        }
    }

    private func transfer(_ xml:PartXML,task:Work,links:[OfficeLink],paths:[String:String],assets:OfficeResources) throws {
        var new=[OfficeLink](),removed=Set<String>(),referenced=Set<String>()
        xml.visit { node in
            for (attr,id) in node.attrs where attr.hasPrefix("r:") || attr=="o:relid" { referenced.insert(id) }
            if node.name=="p:oleObj" { referenced.insert("#OLE") }
        }
        if referenced.contains("#OLE") { throw DeskError("演示稿含 OLE 对象，请先在副本中转换为普通图片。") }
        for item in links {
            let target:String
            switch item.role {
            case "slide","slideLayout","slideMaster","notesSlide","notesMaster","comments":
                if task.role=="slideMaster",item.role=="slideLayout",!referenced.contains(item.id) { continue }
                guard let next=try paths[item.path(in:task.path)] else {
                    if item.role=="slide" && task.role != "notesSlide" { removed.insert(item.id); continue }
                    throw DeskError("缺少幻灯片或母版引用。")
                }
                target=next
            case "hyperlink":
                if referenced.contains(item.id) { new.append(try item.hyperlink(item.id)) }
                continue
            case "author","authors","comment","person","threadedComment","modernComment":
                throw DeskError("演示稿含新版协作批注，暂时无法完整保留。")
            default:
                if OfficeResources.media.contains(item.role),!referenced.contains(item.id) { continue }
                target=try assets.copy(item.path(in:task.path),role:item.role)
            }
            new.append(OfficeLink(item.id,item.type,OfficeLink.relative(target,to:task.destination)))
        }
        if !removed.isEmpty {
            // A jump to an omitted slide must not import that slide. Keep
            // the label/shape, removing only the obsolete click action.
            xml.visit { node in
                node.children.removeAll {
                    ["a:hlinkClick","a:hlinkHover","a:hlinkMouseOver"].contains($0.name) &&
                    removed.contains($0["r:id"] ?? "")
                }
            }
        }
        try xml.checkRelationships(new)
        try output.relate(task.destination,new)
        try output.add(task.destination,type:Self.mime+task.role+"+xml",xml:xml)
    }

    private func defaults(_ doc:SlideParts,assets:OfficeResources) throws {
        try root.mergeNamespaces(doc.root)
        for attr in ["serverZoom","firstSlideNum","showSpecialPlsOnTitleSld","rtl","removePersonalInfoOnSave",
                     "compatMode","strictFirstAndLastChars","autoCompressPictures","bookmarkIdSeed"] {
            root[attr]=doc.root[attr]
        }
        let notes=doc.root.first("p:notesSz")?.copy() ?? PartXML("p:notesSz",["cx":"6858000","cy":"9144000"])
        root.children=[masters,pages,doc.size.copy(),notes]
        if let style=doc.root.first("p:defaultTextStyle") { root.children.append(style.copy()) }
        if let theme=try doc.input.path("theme") { _=try link("theme",assets.copy(theme,role:"theme")) }
        let properties=PartXML("p:presentationPr",["xmlns:p":SlideParts.ns])
        _=link("presProps","ppt/presProps.xml")
        try output.add("ppt/presProps.xml",type:Self.mime+"presProps+xml",xml:properties)
    }

    private func tables(_ source:OfficeSource) throws {
        guard let path=try source.path("tableStyles") else { return }
        let xml=try source.xml(path,expect:"a:tblStyleLst")
        if tableStyles==nil { tableStyles=PartXML(xml.name,xml.attrs) }
        try tableStyles?.mergeNamespaces(xml)
        for style in xml.elements("a:tblStyle") {
            guard let id=style["styleId"] else { throw DeskError("自定义表格样式缺少编号。") }
            let bytes=try style.data()
            if let original=styleData[id] {
                if original != bytes { throw DeskError("两份演示稿的同名自定义表格样式不同。") }
                continue
            }
            try style.checkRelationships([])
            styleData[id]=bytes
            tableStyles?.children.append(style)
        }
    }

    private func comments(_ root:PartXML,from original:[String:PartXML],mapped:inout [String:PartXML]) throws {
        for entry in root.elements("p:cm") {
            guard let id=entry["authorId"],let item=original[id] else { throw DeskError("演示稿中的批注作者缺失。") }
            let author:PartXML
            if let previous=mapped[id] { author=previous }
            else {
                author=item.copy()
                author["id"]=String(authors.children.count)
                authors.children.append(author)
                mapped[id]=author
            }
            nextComment+=1
            author["lastIdx"]=String(nextComment)
            entry["idx"]=String(nextComment)
            entry["authorId"]=author["id"]
        }
    }

    func save(to file:URL) throws {
        if !authors.children.isEmpty {
            let path="ppt/commentAuthors.xml"
            _=link("commentAuthors",path)
            try output.add(path,type:Self.mime+"commentAuthors+xml",xml:authors)
        }
        if let tableStyles {
            _=link("tableStyles","ppt/tableStyles.xml")
            try output.add("ppt/tableStyles.xml",type:Self.mime+"tableStyles+xml",xml:tableStyles)
        }
        try root.checkRelationships(links)
        try output.relate("",[OfficeLink("rId1","officeDocument",Self.main)])
        try output.add(Self.main,type:Self.mime+"presentation.main+xml",xml:root)
        try output.relate(Self.main,links)
        try output.write(to:file)
    }
}
