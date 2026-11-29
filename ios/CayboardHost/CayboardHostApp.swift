import Combine
import CayboardNativeBridge
import SwiftUI

@main
struct CayboardHostApp: App {
    var body: some Scene {
        WindowGroup { HostSetupView() }
    }
}

@MainActor
final class HostSetupModel: ObservableObject {
    @Published var isPreparing = false
    @Published var status = "首次使用前，请准备离线九键词库。"
    @Published var error: String?

    func prepare() {
        guard !isPreparing else { return }
        isPreparing = true
        error = nil
        Task.detached(priority: .userInitiated) {
            do {
                try OfflineResourceInstaller().installAndPrepare()
                await MainActor.run { self.status = "离线九键已准备，可以在系统设置中启用 Cayboard。" }
            } catch {
                await MainActor.run { self.error = error.localizedDescription }
            }
            await MainActor.run { self.isPreparing = false }
        }
    }
}

struct HostSetupView: View {
    @StateObject private var model = HostSetupModel()

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "keyboard.fill")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(Color(red: 0.24, green: 0.39, blue: 0.42), in: RoundedRectangle(cornerRadius: 18))
                Text("Cayboard")
                    .font(.largeTitle.weight(.semibold))
                Text(model.status)
                    .foregroundStyle(.secondary)
                Text("在“设置 > 通用 > 键盘”中添加 Cayboard，并允许完全访问，以便键盘使用本机共享词库和个人记忆。Cayboard 不访问网络。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let error = model.error {
                    Text(error).foregroundStyle(.red).font(.footnote)
                }
                Button(action: model.prepare) {
                    HStack {
                        if model.isPreparing { ProgressView().tint(.white) }
                        Text(model.isPreparing ? "正在准备" : "准备离线九键")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isPreparing)
                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .navigationTitle("键盘设置")
        }
        .task {
            if model.status == "首次使用前，请准备离线九键词库。" {
                model.prepare()
            }
        }
    }
}
