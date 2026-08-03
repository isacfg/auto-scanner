import AppKit
import SwiftUI

@MainActor
final class MacLibraryModel: ObservableObject {
    @Published private(set) var snapshot = LibrarySnapshot()
    @Published var selectedID: UUID?
    @Published var selectedRole: SideRole = .front
    @Published var showingSettings = false
    @Published var restorationQueue = RestorationQueue()
    let store: LocalLibraryStore?
    let files: AssetFileStore?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AutoScanner")
        store = try? LocalLibraryStore(fileURL: support.appendingPathComponent("library.json"))
        files = try? AssetFileStore(rootURL: support.appendingPathComponent("assets"))
        snapshot = store?.snapshot ?? LibrarySnapshot()
    }

    func reload() { snapshot = store?.snapshot ?? LibrarySnapshot() }

    var selectedPhotograph: PhotographRecord? { snapshot.photographs.first(where: { $0.id == selectedID }) }

    func deleteSelected() {
        guard let selectedID else { return }
        try? store?.tombstonePhotograph(id: selectedID); reload(); self.selectedID = nil
    }

    func swapSelected() {
        guard let selectedID else { return }
        try? store?.swapSides(photographID: selectedID); reload()
    }

    func enqueueRestoration() {
        guard let photo = selectedPhotograph, let masterID = photo.front.currentMasterID, let master = snapshot.assets[masterID] else { return }
        restorationQueue.enqueue(master: master)
    }

    func exportSelected() {
        guard let photo = selectedPhotograph, let files, let store else { return }
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        _ = try? ExportService().export(photographs: [photo], assets: store.snapshot.assets, files: files, destination: destination, includeBack: [])
    }
}

struct MacLibraryView: View {
    @ObservedObject var model: MacLibraryModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedID) {
                Section("Biblioteca") {
                    Label("Todas", systemImage: "photo.on.rectangle.angled")
                    ForEach(model.snapshot.sessions) { session in
                        Label("Sessão \(session.createdAt.formatted(date: .abbreviated, time: .shortened))", systemImage: "rectangle.stack")
                    }
                    Label("Fila (\(model.restorationQueue.attempts.count))", systemImage: "clock.arrow.circlepath")
                    Button { model.showingSettings = true } label: { Label("Configurações", systemImage: "gear") }
                }
            }.navigationTitle("Auto Scanner")
        } content: {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], spacing: 16) {
                    ForEach(model.snapshot.photographs.filter { $0.tombstonedAt == nil }) { photo in
                        PhotographTile(photo: photo, selected: photo.id == model.selectedID) { model.selectedID = photo.id }
                    }
                }.padding()
            }.overlay { if model.snapshot.photographs.isEmpty { ContentUnavailableView("Nenhuma fotografia", systemImage: "photo.on.rectangle", description: Text("As fotografias capturadas no iPhone aparecem aqui depois da sincronização.")) } }
            .navigationTitle("Fotografias")
        } detail: {
            InspectorView(model: model)
        }
        .frame(minWidth: 1050, minHeight: 680)
        .sheet(isPresented: $model.showingSettings) { ReplicateSettingsView() }
    }
}

struct ReplicateSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var status: String?
    private let store = KeychainTokenStore()
    private let client = ReplicateClient()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Replicate").font(.title2.bold())
            Text("O token fica somente no Keychain deste Mac. O Auto Scanner usa o CodeFormer fixado e envia apenas o Front Master após confirmação explícita.").font(.callout).foregroundStyle(.secondary)
            SecureField("Token API", text: $token).textFieldStyle(.roundedBorder)
            if let status { Text(status).font(.callout).foregroundStyle(status.hasPrefix("OK") ? .green : .red) }
            HStack {
                Button("Validar") {
                    store.save(token.trimmingCharacters(in: .whitespacesAndNewlines))
                    Task { do { try await client.validateToken(); await MainActor.run { status = "OK — token válido." } } catch { await MainActor.run { status = error.localizedDescription } } }
                }.buttonStyle(.borderedProminent).disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Remover token", role: .destructive) { store.remove(); token = ""; status = "Token removido." }
                Spacer(); Button("Fechar") { dismiss() }
            }
        }.padding(24).frame(width: 520)
        .onAppear { token = store.token ?? "" }
    }
}

struct PhotographTile: View {
    let photo: PhotographRecord
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary).aspectRatio(1.35, contentMode: .fit).overlay { Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary) }
                HStack { Text("#\(photo.order)").font(.headline); Spacer(); Text(photo.syncState.rawValue).font(.caption).foregroundStyle(.secondary) }
                if photo.back != nil { Label("Frente + verso", systemImage: "rectangle.2.swap") .font(.caption) }
            }.padding(10).background(selected ? Color.accentColor.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain).accessibilityLabel("Fotografia \(photo.order)")
    }
}

struct InspectorView: View {
    @ObservedObject var model: MacLibraryModel

    var body: some View {
        Group {
            if let photo = model.selectedPhotograph {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack { Text("Fotografia #\(photo.order)").font(.title2.bold()); Spacer(); Menu { Button("Trocar Frente/Verso") { model.swapSelected() }; Button("Excluir fotografia", role: .destructive) { model.deleteSelected() } } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton) }
                        Picker("Lado", selection: $model.selectedRole) { Text("Frente").tag(SideRole.front); Text("Verso").tag(SideRole.back) }.pickerStyle(.segmented)
                        sideCard(photo: photo)
                        GroupBox("Restauração") {
                            Text("Selecione o Master atual da Frente e confirme antes de enviar qualquer imagem para a nuvem.").font(.callout).foregroundStyle(.secondary)
                            Button("Adicionar à fila") { model.enqueueRestoration() }.buttonStyle(.borderedProminent).disabled(photo.front.currentMasterID == nil)
                        }
                        GroupBox("Exportação") { Button("Exportar pelo Finder…") { model.exportSelected() }.disabled(model.files == nil) }
                        GroupBox("Sincronização") { Label(photo.syncState.rawValue, systemImage: "icloud").foregroundStyle(.secondary); if !photo.warnings.isEmpty { Label(photo.warnings.joined(separator: ", "), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
                    }.padding()
                }
            } else { ContentUnavailableView("Selecione uma fotografia", systemImage: "sidebar.right") }
        }.navigationTitle("Inspetor")
    }

    @ViewBuilder private func sideCard(photo: PhotographRecord) -> some View {
        let side = model.selectedRole == .front ? photo.front : photo.back
        GroupBox(model.selectedRole == .front ? "Frente" : "Verso") {
            if let side { VStack(alignment: .leading) { Text("Side \(side.id.uuidString.prefix(8))").font(.caption.monospaced()); Text(side.currentMasterID == nil ? "Sem Master" : "Master disponível"); Button("Corrigir Master…") {}.disabled(side.currentMasterID == nil) } } else { Text("Verso ainda não capturado.").foregroundStyle(.secondary) }
        }
    }
}
