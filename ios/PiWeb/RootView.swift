import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @State private var scanning = false
    @State private var removeTarget: Pairing?

    var body: some View {
        ZStack {
            Color(UIColor.systemBackground).ignoresSafeArea()
            if let web = model.web {
                WebContainer(controller: web)
                    .id(ObjectIdentifier(web))
                    .ignoresSafeArea()
                    .opacity(model.showList ? 0 : 1)
                    .allowsHitTesting(!model.showList)
            }
            if model.showList || model.web == nil {
                ComputersListView(scanning: $scanning, removeTarget: $removeTarget)
            }
            if !model.showList, model.web != nil, model.bannerOn || model.reconnected {
                VStack {
                    BannerView(text: model.reconnected ? "✓ Reconnected" : bannerText(model.step), ok: model.reconnected)
                        .padding(.top, 8)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            if let toast = model.toastText {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 14))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.82)))
                        .padding(.bottom, 40)
                }
                .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $scanning) {
            QRScannerView(onCode: { code in
                scanning = false
                model.pair(code)
            }, onCancel: {
                scanning = false
            })
            .ignoresSafeArea()
        }
        .alert(model.alertTitle ?? "Pi Web", isPresented: Binding(get: { model.alertText != nil }, set: { if !$0 { model.alertText = nil } })) {
            Button("OK", role: .cancel) { model.alertText = nil }
        } message: {
            Text(model.alertText ?? "")
        }
    }

    private func bannerText(_ step: Step) -> String {
        switch step {
        case .node: return "Connection lost. Reconnecting…"
        case .computer: return "Looking for the computer…"
        case .answer: return "Computer found, reconnecting…"
        }
    }
}

struct WebContainer: UIViewControllerRepresentable {
    let controller: WebScreenController

    func makeUIViewController(context: Context) -> WebScreenController { controller }
    func updateUIViewController(_ uiViewController: WebScreenController, context: Context) {}
}

struct BannerView: View {
    let text: String
    let ok: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !ok {
                ProgressView().tint(.white)
            }
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Capsule().fill(ok ? Color.green : Color.accentColor))
    }
}

struct ComputersListView: View {
    @EnvironmentObject var model: AppModel
    @Binding var scanning: Bool
    @Binding var removeTarget: Pairing?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                if model.computers.isEmpty {
                    Text("Choose “Connect a Phone…” in Pi Web's menu on your computer, then scan the code.")
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .padding(.top, 22)
                } else {
                    HStack {
                        Spacer(minLength: 0)
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(model.computers, id: \.id) { c in
                                ComputerCard(computer: c, isCurrent: c.id == model.currentID) { target in
                                    removeTarget = target
                                }
                            }
                        }
                        .frame(maxWidth: 360)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 24)
                }
                Button {
                    scanning = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode.viewfinder")
                        Text("Scan Code").font(.system(size: 15, weight: .medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 22)
            }
            .padding(24)
        }
        .background(Color(UIColor.systemBackground).ignoresSafeArea())
        .confirmationDialog(removeTarget.map { "Remove \($0.name)?" } ?? "",
                            isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let t = removeTarget { model.remove(t) }
                removeTarget = nil
            }
            Button("Cancel", role: .cancel) { removeTarget = nil }
        } message: {
            Text("To connect to it again, scan its code.")
        }
    }

    private var columns: [GridItem] {
        model.computers.count == 1
            ? [GridItem(.flexible(), spacing: 16)]
            : [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)]
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "globe")
                .font(.system(size: 28, weight: .medium))
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color(UIColor.secondarySystemBackground)))
            VStack(alignment: .leading, spacing: 3) {
                Text("Pi Web")
                    .font(.system(size: 22, weight: .medium))
                Text("app v1.0.0")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }
}

struct ComputerCard: View {
    @EnvironmentObject var model: AppModel
    let computer: Pairing
    let isCurrent: Bool
    let onRemove: (Pairing) -> Void

    private var state: ConnState { isCurrent ? model.state : .idle }
    private var pageOpen: Bool { isCurrent && state == .idle && model.web != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color(UIColor.secondarySystemBackground))
                if let img = Pictures.shared.image(computer.id) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .clipped()
                } else if state == .idle {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 34))
                        .opacity(0.35)
                }
                if state != .idle {
                    stateOverlay
                }
                if state != .connecting {
                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                onRemove(computer)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(Color(UIColor.systemBackground)))
                                    .overlay(Circle().stroke(Color(UIColor.separator), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .padding(8)
                        }
                        Spacer()
                    }
                }
            }
            .aspectRatio(4.0 / 5.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(pageOpen ? Color.accentColor : Color(UIColor.separator), lineWidth: pageOpen ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture {
                if state != .connecting {
                    model.open(computer)
                }
            }

            Text(computer.name)
                .font(.system(size: 14))
                .lineLimit(1)
                .padding(.top, 8)

            if pageOpen {
                Text(model.wayText.isEmpty ? " " : model.wayText)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .padding(.top, 2)
            }
        }
    }

    @ViewBuilder private var stateOverlay: some View {
        VStack(spacing: 10) {
            if state == .connecting {
                ProgressView()
                Text(stepText)
                    .font(.system(size: 13))
                    .multilineTextAlignment(.center)
                Button("Stop") {
                    model.showComputers()
                }
                .font(.system(size: 14, weight: .medium))
            } else {
                Text(errorText)
                    .font(.system(size: 13))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                Button("Retry") {
                    model.retry(computer)
                }
                .font(.system(size: 14, weight: .medium))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(UIColor.systemBackground).opacity(0.92))
    }

    private var stepText: String {
        switch model.step {
        case .node: return "Connecting to a node…"
        case .computer: return "Looking for the computer…"
        case .answer: return "Computer found, reconnecting…"
        }
    }

    private var errorText: String {
        switch state {
        case .noNode: return "No connection to the internet or the nodes."
        case .stranger: return "Another device answered in its place, and was refused. Create a new key on the computer, then scan its code."
        default: return "No answer. Is it on, with Phone Access in Pi Web's menu checked?"
        }
    }
}
