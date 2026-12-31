import AppKit
import SwiftUI
import ValheimServerCore

private struct LegalDocumentReader: View {
    let agreement: LegalAgreement
    @State private var selection: String?

    var body: some View {
        let selected = agreement.documents.first { $0.id == selection } ?? agreement.documents.first
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ForEach(agreement.documents) { document in
                    Button {
                        selection = document.id
                    } label: {
                        Label(document.title, systemImage: document.id == selected?.id ? "checkmark.circle.fill" : "doc.text")
                    }
                    .accessibilityAddTraits(document.id == selected?.id ? .isSelected : [])
                }
            }
            if let selected {
                ScrollView {
                    Text(selected.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                .id(selected.id)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(selected.title)
            }
        }
    }
}

struct LegalAgreementView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Unofficial Valheim Server Manager").font(.title2.bold())
            Text("An independent community utility. Not affiliated with or endorsed by Iron Gate, Coffee Stain, Valve, or Apple.")
                .foregroundStyle(.secondary)
            if let agreement = model.legalAgreement {
                LegalDocumentReader(agreement: agreement)
                Text("This license permits personal, noncommercial use only. Commercial hosting and enterprise use are prohibited. Keep an independent backup. Review provider terms before using the idle CPU limit or scheduled tasks.")
                    .font(.callout)
                Toggle("I have had the opportunity to review the license, use terms and privacy notice. I agree to the license and use terms.", isOn: Binding(
                    get: { model.legalAcknowledgement }, set: { model.legalAcknowledgement = $0 }
                ))
                Text("Acceptance is recorded locally for this document version. Declining quits this interface. It does not stop a server already running under an installed background agent.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Decline and quit") { NSApp.terminate(nil) }
                    Spacer()
                    Button("Accept and continue") { model.acceptLegalAgreement() }
                        .buttonStyle(.borderedProminent).disabled(!model.legalAcknowledgement)
                }
            } else {
                Text("The bundled license or use terms are missing. Rebuild or reinstall the complete app. Server controls remain unavailable.")
                    .foregroundStyle(.red)
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(24)
        .frame(minWidth: 900, minHeight: 700)
    }
}

struct AgreementGatedRootView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Group {
            if model.hasAcceptedLegalAgreement { RootView() }
            else { LegalAgreementView() }
        }
    }
}

struct LegalGateMenu: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text("Review and accept the license in the main window.")
        Button("Show terms") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
        Button("Quit") { NSApp.terminate(nil) }
    }
}

struct LegalDocumentsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("License and notices").font(.title2.bold())
            if let agreement = model.legalAgreement {
                LegalDocumentReader(agreement: agreement)
            } else { Text("The bundled documents are missing.") }
            HStack { Spacer(); Button("Close") { model.showsLegalDocuments = false } }
        }.padding(24).frame(width: 900, height: 700)
    }
}
