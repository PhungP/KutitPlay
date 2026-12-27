import SwiftUI

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 8) {
                        Image("Logo").resizable().frame(width: 88, height: 88).accessibilityHidden(true)
                        Text("KutitPlay").font(.title2.weight(.semibold))
                        Text("Phiên bản \(info("CFBundleShortVersionString")) (\(info("CFBundleVersion")))")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    Text("Trình phát nhạc cho file của bạn: trên máy, NAS và Google Drive, OneDrive. Phát WAV, AIFF, ALAC, FLAC, MP3, AAC.")
                }
                Section("Nhà phát triển") {
                    Text(verbatim: "Phan Kim Phụng")
                    Link("Mã nguồn trên GitHub", destination: URL(string: "https://github.com/PhungP/KutitPlay")!)
                }
                Section("Quyền riêng tư") {
                    Text("KutitPlay không tự thu thập dữ liệu và không theo dõi bạn. Ứng dụng chỉ kết nối đến nguồn nhạc bạn thêm, loa bạn chọn, và MusicBrainz, iTunes, Deezer khi bạn mở màn tìm ảnh bìa.")
                    Text("Riêng Google Cast dùng thư viện của Google. Khi mở màn đang phát hoặc chọn loa, thư viện này được bật và tự gửi dữ liệu chẩn đoán, sử dụng cho Google.")
                }
                Section("Nguồn dữ liệu và mã nguồn dùng lại") {
                    Link("MusicBrainz", destination: URL(string: "https://musicbrainz.org")!)
                    Link("Cover Art Archive", destination: URL(string: "https://coverartarchive.org")!)
                    Link("iTunes Search API", destination: URL(string: "https://performance-partners.apple.com/search-api")!)
                    Link("Deezer", destination: URL(string: "https://www.deezer.com")!)
                    NavigationLink("GRDB.swift (giấy phép MIT)") {
                        ScrollView { Text(verbatim: Self.grdbLicense).font(.footnote).padding() }
                            .navigationTitle("GRDB.swift")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Giới thiệu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Xong") { dismiss() } }
        }
    }

    private func info(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
    }

    /// MIT asks for its notice to travel with the app.
    private static let grdbLicense = """
    Copyright (C) 2015-2025 Gwendal Roué

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
}
