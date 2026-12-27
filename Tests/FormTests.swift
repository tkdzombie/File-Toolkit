import AppKit
import PDFKit

enum FormTests {
    // Generate a known AcroForm independently of PDFKit's field writer.
    static func sample(_ target:URL, signed:Bool = false) throws {
        let title = "BT /Helv 20 Tf 30 446 Td (Registration) Tj 0 -55 Td /Helv 12 Tf (Name) Tj 0 -83 Td (City) Tj 38 -90 Td (Request a copy) Tj 0 -70 Td (Room A) Tj 150 0 Td (Room B) Tj ET"
        let mark = "q 0 0 0 RG 2 w 3 10 m 8 4 l 17 17 l S Q"
        let text = "q 0.9 0.93 1 rg 0 0 280 28 re f Q"
        func stream(_ dict:String,_ body:String) -> String {
            "<< \(dict) /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
        }
        let appearance = "/Type /XObject /Subtype /Form /BBox [0 0 20 20]"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /AcroForm << /DR << /Font << /Helv 4 0 R >> >> /DA (/Helv 13 Tf 0 g) /Fields [6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 11 0 R 17 0 R] >> >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 360 500] /Contents 5 0 R /Resources << /Font << /Helv 4 0 R >> >> /Annots [6 0 R 7 0 R 8 0 R 9 0 R 10 0 R 12 0 R 13 0 R 17 0 R] >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
            stream("",title),
            "<< /Type /Annot /Subtype /Widget /FT /Tx /F 4 /T (Name) /P 3 0 R /MaxLen 20 /Rect [30 350 310 378] /DA (/Helv 14 Tf 0 g) /AP << /N 16 0 R >> >>",
            "<< /Type /Annot /Subtype /Widget /FT /Ch /Ff 131072 /F 4 /T (City) /Opt [(Berlin)(Paris)(Shanghai)] /V (Paris) /P 3 0 R /Rect [30 270 310 298] /DA (/Helv 14 Tf 0 g) /AP << /N 16 0 R >> >>",
            "<< /Type /Annot /Subtype /Widget /FT /Btn /F 4 /T (Copy) /P 3 0 R /Rect [30 212 50 232] /V /Off /AS /Off /AP << /N << /Yes 14 0 R /Off 15 0 R >> >> >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 1 /T (Locked) /V (READ ONLY) /P 3 0 R /Rect [30 90 200 110] >>",
            "<< /Type /Annot /Subtype /Widget /FT /Tx /Ff 8192 /T (Password) /P 3 0 R /Rect [30 60 200 80] >>",
            "<< /FT /Btn /Ff 32768 /T (Room) /V /A /Kids [12 0 R 13 0 R] >>",
            "<< /Type /Annot /Subtype /Widget /F 4 /Parent 11 0 R /Rect [30 142 50 162] /P 3 0 R /AS /A /AP << /N << /A 14 0 R /Off 15 0 R >> >> >>",
            "<< /Type /Annot /Subtype /Widget /F 4 /Parent 11 0 R /Rect [180 142 200 162] /P 3 0 R /AS /Off /AP << /N << /B 14 0 R /Off 15 0 R >> >> >>",
            stream(appearance,mark),stream(appearance,"q Q"),
            stream("/Type /XObject /Subtype /Form /BBox [0 0 280 28]",text),
            "<< /Type /Annot /Subtype /Widget /FT /Sig /T (Signature) /P 3 0 R /Rect [30 12 250 35] \(signed ? "/V << /Type /Sig /Name (Flag) >>" : "") >>"
        ]
        try writePDF(objects,to:target)
    }
    static func writePDF(_ objects:[String], to target:URL) throws {
        var pdf = "%PDF-1.7\n", offsets = [Int]()
        for (i,object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(i+1) 0 obj\n\(object)\nendobj\n"
        }
        let start = pdf.utf8.count
        pdf += "xref\n0 \(objects.count+1)\n0000000000 65535 f \n"
        for offset in offsets { pdf += String(format:"%010d 00000 n \n",offset) }
        pdf += "trailer\n<< /Size \(objects.count+1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        try Data(pdf.utf8).write(to:target)
    }

    @MainActor static func run() async throws {
        let f = try TestFiles()
        defer { f.clean() }
        let test = f("单据.pdf")
        try sample(test)
        let original = try Data(contentsOf:test)
        let desk = Desk()
        defer { desk.cleanup() }
        desk.load([test],as:.form)
        try await BatchTests.wait(desk)
        desk.openForm()
        try await BatchTests.wait(desk)
        guard var form = desk.form else { throw DeskError("未读到表单 \(desk.error ?? "")") }
        try expect(Set(form.fields.map(\.name)) == Set(["Name","City","Room","Copy"]),"排除只读、密码、签名，合并单选组 \(form.fields.map(\.name))")
        try expect(form.values["City"] == "Paris" && form.values["Room"] == "A","读取选择内容 \(form.values)")
        form.values["Name"] = String(repeating:"a",count:25)
        try reject("拒绝静默截断过长文本") { try form.write(to:f("长文本.pdf")) }
        form.values["Name"] = "测试中文 Sample"
        form.values["City"] = "Missing"
        try reject("限制下拉菜单取值") { try form.write(to:f("坏选项.pdf")) }
        form.values["City"] = "Shanghai"
        form.values["Copy"] = "Yes"
        form.values["Room"] = "B"
        desk.applyForm(form)
        try await BatchTests.wait(desk)
        try expect(desk.error == nil && desk.pages[0].source != test && desk.original(desk.pages[0]) == test, "原件归属 \(desk.error ?? "")")
        let output = try desk.job().execute(to:f("填写.pdf")) { _,_ in }
        try LocalPDF.run(["--check",output.path],strict:true)
        let updated = try FormDraft.read(desk.pages)
        try expect(updated.values == form.values,"回读所有填入字段 \(updated.values)")
        let pdf = PDFDocument(url:output)!
        try expect(pdf.page(at:0)?.annotations.first(where:{$0.fieldName == "Locked"})?.widgetStringValue == "READ ONLY","只读域保持不变")
        try expect(try Data(contentsOf:test) == original,"原表单字节不变")
        try reject("另存时禁止覆盖原件") { _ = try desk.job().execute(to:test,replace:true) { _,_ in } }
        desk.undo()
        try expect(desk.pages[0].source == test, "撤销整次填写")
        desk.redo()
        desk.options.flatten = true
        let fixed = try desk.job().execute(to:f("固定.pdf")) { _,_ in }
        try LocalPDF.run(["--check",fixed.path],strict:true)
        let flat = PDFDocument(url:fixed)!
        try expect(flat.page(at:0)?.annotations.contains(where:{$0.type=="Widget"}) == false,"固化后没有可编辑表单")
        try expect(flat.string?.contains("Sample") == true && flat.string?.contains("Shanghai") == true, "固化后外观存在 \(flat.string ?? "-")")
        try expect(flat.string?.contains("READ ONLY") == true,"固化保留无外观的只读内容")
        try sample(f("signed.pdf"),signed:true)
        try reject("已签字原件应拒绝") { _ = try FormDraft.read([Sheet(source:f("signed.pdf"))]) }
        desk.setCrop(CGRect(x:0,y:0,width:0.5,height:0.5),for:desk.pages[0].id)
        try reject("阻止从已裁剪的页面读取隐藏字段") { _ = try FormDraft.read(desk.pages) }
        print("OK  AcroForm CJK, text limits, check, grouped radio, choices, permissions, round trip, undo, flatten")
    }
}
