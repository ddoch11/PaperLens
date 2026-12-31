import AppKit
import PaperLensCore

/// Copies of a paper outside the app: a plain folder, or notes in an Obsidian vault. The originals stay in the
/// app's own library either way.
extension AppStore {
    /// Whether there is a place to save to: "only in the app" has none.
    var savesFiles: Bool { settings.plainFolder != nil || settings.vaultConfig != nil }

    /// The copy in the plain folder, when it is still there.
    func savedCopy(of entry: LibraryEntry) -> URL? {
        guard let path = entry.filesPath, let copy = settings.plainFolder?.appendingPathComponent(path), FileManager.default.fileExists(atPath: copy.path) else { return nil }
        return copy
    }

    /// The button and the menu items say where the files go.
    var saveLabel: String { settings.keepFiles == "obsidian" ? L("Save to Obsidian") : L("Save to Folder") }

    func saveSelected() { if let id = selectedID { saveFiles(id) } }

    func saveFiles(_ id: String) {
        guard let entry = entry(id), let doc = document(for: id) else { return }
        let obsidian = settings.keepFiles == "obsidian"
        if isWeb(id) { flash(obsidian ? L("Web pages can't be saved to Obsidian yet") : L("Web pages can't be saved to the folder yet")); return }
        do {
            if let config = settings.vaultConfig {
                let result = try VaultExporter.export(document: doc, paperDirectory: directory(for: entry), config: config)
                update(id) { $0.vaultNotePath = result.noteURL.path }
                flash(result.createdNote ? L("Saved to Obsidian: \(result.noteURL.lastPathComponent)") : L("Updated in Obsidian: \(result.noteURL.lastPathComponent)"))
            } else if let root = settings.plainFolder {
                let path = try PlainFolder(root: root).save(doc, from: directory(for: entry), folder: folders.folder(containing: id)?.name, last: entry.filesPath)
                update(id) { $0.filesPath = path }
                flash(L("Saved to the folder: \(path)"))
            } else {
                flash(obsidian ? L("Choose a vault in the settings first") : L("Choose a folder in the settings first"))
            }
        } catch {
            flash(L("Couldn't save the files: \(error.localizedDescription)"))
        }
    }

    /// Figures that came later go to the copies there are.
    func saveLateFigures(_ paths: [String], of id: String, paper: Paper, from directory: URL) {
        if let config = settings.vaultConfig {
            try? VaultExporter.addFigures(paths, of: paper, paperDirectory: directory, config: config)
        } else if let root = settings.plainFolder, let last = entry(id)?.filesPath {
            try? PlainFolder(root: root).addFigures(paths, to: last, from: directory)
        }
    }

    /// The copies stand in folders named like the ones in the sidebar: after a change there they move along.
    func moveFiles(from old: LibraryFolders) {
        guard let root = settings.plainFolder else { return }
        let plain = PlainFolder(root: root)
        do {
            // Two sidebar folders with one name share a real folder: then only the papers move.
            func only(_ name: String, in all: LibraryFolders) -> Bool { all.folders.filter { $0.name == name }.count == 1 }
            for f in folders.folders {
                guard let before = old.folder(f.id)?.name, before != f.name, only(before, in: old), only(f.name, in: folders),
                      try plain.renameFolder(before, to: f.name) else { continue }
                for e in library { if let path = e.filesPath { setFilesPath(PlainFolder.renamed(path, folder: before, to: f.name), of: e) } }
            }
            for e in library {
                if let path = e.filesPath, let now = try plain.move(path, toFolder: folders.folder(containing: e.id)?.name) { setFilesPath(now, of: e) }
            }
        } catch {
            flash(L("Couldn't move the files in the folder: \(error.localizedDescription)"))
        }
        for gone in Set(old.folders.map(\.name)).subtracting(folders.folders.map(\.name)) { plain.removeIfEmpty(folder: gone) }
    }

    private func setFilesPath(_ path: String, of e: LibraryEntry) {
        if path != e.filesPath { update(e.id) { $0.filesPath = path } }
    }
}
