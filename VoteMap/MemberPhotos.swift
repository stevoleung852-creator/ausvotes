import SwiftUI
import UIKit

// MARK: - Data (built by tools/fetch_photos.py from Wikimedia Commons)

struct PhotoData: Codable {
    let source: String
    let photos: [MemberPhoto]
}

/// One freely licensed photo of a current federal MP or senator, with the credit its licence asks for.
struct MemberPhoto: Codable {
    /// Lower-case ASCII names this person appears under in our data (see `MemberPhotos.key`).
    let names: [String]
    /// Small square JPEG, base64.
    let image: String
    let credit: String
    let license: String
    let licenseURL: String
    let page: String

    var creditLine: String {
        credit.isEmpty ? "Photo: Wikimedia Commons, \(license)" : "Photo: \(credit), \(license)"
    }
}

/// Looks up photos by name; decodes each image once.
@MainActor
final class MemberPhotos {
    private let byName: [String: MemberPhoto]
    private var images: [String: UIImage] = [:]

    init(_ data: PhotoData?) {
        var map: [String: MemberPhoto] = [:]
        for p in data?.photos ?? [] { for n in p.names { map[n] = p } }
        byName = map
    }

    /// Same normalisation as fetch_photos.py: accents dropped, lower case, letters only.
    nonisolated static func key(_ name: String) -> String {
        let ascii = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en"))
            .lowercased()
        let letters = String(ascii.map { ("a"..."z").contains($0) ? $0 : " " })
        return letters.split(separator: " ").joined(separator: " ")
    }

    func photo(for name: String) -> MemberPhoto? { byName[Self.key(name)] }

    func image(for name: String) -> (UIImage, MemberPhoto)? {
        let k = Self.key(name)
        guard let p = byName[k] else { return nil }
        if let cached = images[k] { return (cached, p) }
        guard let data = Data(base64Encoded: p.image), let img = UIImage(data: data) else { return nil }
        images[k] = img
        return (img, p)
    }
}

// MARK: - View

/// A member's photo in a circle, or their initials when there's no free photo.
/// Touch and hold the photo for its credit and a link to the original on Wikimedia Commons.
struct MemberAvatar: View {
    @Environment(DataStore.self) private var store
    let name: String
    var party: Party?
    var size: CGFloat = 36

    var body: some View {
        if let (image, photo) = store.photos.image(for: name) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(.circle)
                .overlay(Circle().strokeBorder((party?.color ?? .secondary).opacity(0.9), lineWidth: size > 44 ? 2 : 1.5))
                .contextMenu {
                    Text(photo.creditLine)
                    if let url = URL(string: photo.page) {
                        Link(destination: url) { Label("View on Wikimedia Commons", systemImage: "photo") }
                    }
                    if let url = URL(string: photo.licenseURL) {
                        Link(destination: url) { Label("Licence: \(photo.license)", systemImage: "doc.text") }
                    }
                }
                .accessibilityLabel("Photo of \(name)")
        } else {
            Text(initials)
                .font(.system(size: size * 0.38, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background((party?.color ?? .gray).opacity(0.75), in: .circle)
                .accessibilityHidden(true)
        }
    }

    private var initials: String {
        let words = name.split(separator: " ")
        return String([words.first?.first, words.count > 1 ? words.last?.first : nil].compactMap { $0 }).uppercased()
    }
}
