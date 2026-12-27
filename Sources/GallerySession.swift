import Foundation

extension Sheet {
    var isOfficePlaceholder:Bool {
        let ext=source.pathExtension.lowercased()
        return OfficeParts.extensions.contains(ext) || TextInput.delimited.contains(ext)
    }
}

extension MediaSelection {
    enum Choice { case all, none, invert }
    struct Saved {
        let count:Int
        let excluded:Set<Int>
        let source:URL?
        let png:Bool
        let minEdge:Int
        let oneCopy:Bool
    }
    var saved:Saved {
        Saved(count:collection.images.count,excluded:Set(collection.images.indices).subtracting(chosen),
              source:source,png:png,minEdge:minEdge,oneCopy:oneCopy)
    }
    mutating func restore(_ prior:Saved) {
        guard collection.images.count>=prior.count else { return }
        chosen.subtract(prior.excluded)
        source=prior.source
        png=prior.png
        minEdge=prior.minEdge
        oneCopy=prior.oneCopy
    }
}

extension Desk {
    func clearMedia() {
        previousMedia=nil
        if mediaFocus != nil { mediaFocus=nil }
        if media != nil { media=nil }
        if mediaIssue != nil { mediaIssue=nil }
        mediaRequest=UUID()
    }
    func prepareMedia() async {
        guard tool == .extract,media==nil,!Task.isCancelled else { return }
        let request=mediaRequest
        do {
            let task=try job(preparingImages:true)
            let worker=Task.detached(priority:.userInitiated) { try MediaCollection(task) }
            let library=try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
            guard tool == .extract,request==mediaRequest,!Task.isCancelled else { return }
            var picked=MediaSelection(library)
            if let previousMedia { picked.restore(previousMedia) }
            previousMedia=nil
            mediaIssue=nil
            media=picked
        } catch is CancellationError { return }
        catch {
            guard tool == .extract,request==mediaRequest,!Task.isCancelled else { return }
            mediaIssue=error.localizedDescription
        }
    }
    func setMediaChoice(_ choice:MediaSelection.Choice) {
        guard var picked=media else { return }
        let ids=picked.visible.map(\.id)
        switch choice {
        case .all: picked.chosen.formUnion(ids)
        case .none: picked.chosen.subtract(ids)
        case .invert: picked.chosen.formSymmetricDifference(ids)
        }
        media=picked
    }
    func toggleMedia(_ id:Int) {
        guard var picked=media,picked.collection.images.indices.contains(id) else { return }
        if !picked.chosen.insert(id).inserted { picked.chosen.remove(id) }
        media=picked
    }
}
