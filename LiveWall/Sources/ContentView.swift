import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// PhotosPicker から動画ファイルを受け取るための Transferable 型
struct Movie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            if FileManager.default.fileExists(atPath: copy.path) {
                try FileManager.default.removeItem(at: copy)
            }
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Movie(url: copy)
        }
    }
}

struct ContentView: View {
    @State private var selectedItem: PhotosPickerItem?
    @State private var movieURL: URL?
    @State private var player: AVPlayer?
    @State private var lengthSeconds: Double = 5
    @State private var isConverting = false
    @State private var statusMessage = "まず動画を選んでください。"
    @State private var isError = false

    private let lengthOptions: [Double] = [3, 5, 8]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    // プレビュー
                    ZStack {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.secondary.opacity(0.15))
                        if let player {
                            VideoPlayer(player: player)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "video.badge.plus")
                                    .font(.largeTitle)
                                Text("プレビュー")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .aspectRatio(9.0 / 19.5, contentMode: .fit)
                    .frame(maxHeight: 420)

                    // 動画を選ぶ
                    PhotosPicker(selection: $selectedItem, matching: .videos) {
                        Label("動画を選ぶ", systemImage: "photo.on.rectangle.angled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    // 長さ
                    VStack(alignment: .leading, spacing: 8) {
                        Text("長さ（動画が短い場合はその長さまで）")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Picker("長さ", selection: $lengthSeconds) {
                            ForEach(lengthOptions, id: \.self) { sec in
                                Text("\(Int(sec))秒").tag(sec)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // 変換ボタン
                    Button {
                        Task { await convert() }
                    } label: {
                        if isConverting {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("Live Photoに変換して保存", systemImage: "livephoto")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(movieURL == nil || isConverting)

                    // 状態メッセージ
                    Text(statusMessage)
                        .font(.callout)
                        .foregroundStyle(isError ? .red : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Text("変換したLive Photoは写真アプリに保存されます。ロック画面に設定するには「設定 ＞ 壁紙」からそのLive Photoを選んでください。音声は含まれません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .navigationTitle("LiveWall")
        }
        .onChange(of: selectedItem) { _, newItem in
            guard let newItem else { return }
            Task { await loadMovie(from: newItem) }
        }
    }

    private func loadMovie(from item: PhotosPickerItem) async {
        isError = false
        do {
            if let movie = try await item.loadTransferable(type: Movie.self) {
                movieURL = movie.url
                let newPlayer = AVPlayer(url: movie.url)
                player = newPlayer
                newPlayer.play()
                statusMessage = "動画を読み込みました。「Live Photoに変換して保存」を押してください。"
            } else {
                isError = true
                statusMessage = "動画を読み込めませんでした。別の動画で試してください。"
            }
        } catch {
            isError = true
            statusMessage = "読み込みに失敗しました: \(error.localizedDescription)"
        }
    }

    private func convert() async {
        guard let url = movieURL else { return }
        isConverting = true
        isError = false
        statusMessage = "変換中です。終わるまでアプリを閉じないでください…"
        do {
            try await LivePhotoConverter.convert(videoURL: url, maxDuration: lengthSeconds)
            statusMessage = "できました！写真アプリにLive Photoを保存しました。「設定 ＞ 壁紙」から設定してください。"
            player?.pause()
        } catch {
            isError = true
            statusMessage = "変換に失敗しました: \(error.localizedDescription)"
        }
        isConverting = false
    }
}

#Preview {
    ContentView()
}
