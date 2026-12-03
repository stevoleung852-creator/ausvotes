import SwiftUI
import MapKit

enum ColorMode: String, CaseIterable, Identifiable {
    case winner = "Winner"
    case strength = "Party vote %"
    var id: String { rawValue }
}

private struct MapPiece: Identifiable {
    let id: String
    let seatName: String
    let polygon: MKPolygon
}

private struct Place: Identifiable {
    let name: String
    let lat: Double, lon: Double, span: Double
    var id: String { name }
}

private let federalPlaces: [Place] = [
    .init(name: "All of Australia", lat: -27.5, lon: 134, span: 40),
    .init(name: "Sydney", lat: -33.85, lon: 151.0, span: 0.9),
    .init(name: "Melbourne", lat: -37.85, lon: 145.0, span: 0.9),
    .init(name: "Brisbane", lat: -27.5, lon: 153.0, span: 0.9),
    .init(name: "Perth", lat: -31.95, lon: 115.9, span: 0.9),
    .init(name: "Adelaide", lat: -34.9, lon: 138.6, span: 0.7),
    .init(name: "Canberra", lat: -35.3, lon: 149.1, span: 0.7),
    .init(name: "Hobart", lat: -42.9, lon: 147.3, span: 0.9),
    .init(name: "Darwin", lat: -12.45, lon: 130.9, span: 0.6),
]
private let statePlaces: [Jurisdiction: [Place]] = [
    .nsw: [.init(name: "All of NSW", lat: -32.5, lon: 147.0, span: 10),
           .init(name: "Sydney", lat: -33.85, lon: 151.0, span: 0.9),
           .init(name: "Newcastle & Hunter", lat: -32.85, lon: 151.6, span: 1.0),
           .init(name: "Wollongong", lat: -34.45, lon: 150.85, span: 0.5)],
    .vic: [.init(name: "All of Victoria", lat: -36.9, lon: 145.0, span: 8),
           .init(name: "Melbourne", lat: -37.83, lon: 145.0, span: 0.8),
           .init(name: "Geelong", lat: -38.15, lon: 144.35, span: 0.5),
           .init(name: "Ballarat & Bendigo", lat: -37.1, lon: 144.0, span: 1.6)],
    .qld: [.init(name: "All of Queensland", lat: -20.5, lon: 145.0, span: 20),
           .init(name: "Brisbane", lat: -27.47, lon: 153.0, span: 0.9),
           .init(name: "Gold Coast", lat: -28.0, lon: 153.35, span: 0.6),
           .init(name: "Townsville & Cairns", lat: -18.3, lon: 146.2, span: 3.5)],
    .wa:  [.init(name: "All of WA", lat: -25.5, lon: 121.5, span: 22),
           .init(name: "Perth", lat: -31.95, lon: 115.9, span: 0.9),
           .init(name: "South West", lat: -33.6, lon: 115.9, span: 2.2)],
    .sa:  [.init(name: "All of SA", lat: -32.0, lon: 135.5, span: 12),
           .init(name: "Adelaide", lat: -34.9, lon: 138.6, span: 0.7)],
    .tas: [.init(name: "All of Tasmania", lat: -42.0, lon: 146.6, span: 3.2),
           .init(name: "Hobart", lat: -42.88, lon: 147.33, span: 0.6)],
    .act: [.init(name: "All of the ACT", lat: -35.45, lon: 149.0, span: 0.9),
           .init(name: "Canberra", lat: -35.28, lon: 149.12, span: 0.35)],
    .nt:  [.init(name: "All of the NT", lat: -19.5, lon: 133.5, span: 16),
           .init(name: "Darwin", lat: -12.45, lon: 130.9, span: 0.4),
           .init(name: "Alice Springs", lat: -23.7, lon: 133.88, span: 0.25)],
]

struct MapScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app

    @State private var colorMode: ColorMode = .winner
    @State private var strengthParty: Party = .ALP
    @State private var selectedSeat: Seat?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var camera: MapCameraPosition = .region(Self.region(federalPlaces[0]))
    @State private var visibleRect: MKMapRect?
    /// Zoom to the selected jurisdiction the first time the map appears (e.g. opened from Home's LIVE card),
    /// but keep the user's own zoom when they come back to it.
    @State private var didFrameInitially = false
    /// Share of the screen the electorate panel takes on wide screens (drag the divider to change it).
    @AppStorage("map.panelShare") private var panelShare = 0.5
    /// The share while the divider is being dragged.
    @State private var dragShare: Double?
    /// Finding an electorate by name.
    @State private var search = ""
    @State private var searching = false

    private var election: Election? { app.electionID(in: store).flatMap(store.election) }

    var body: some View {
        let election = election
        let seatsByMap = Dictionary((election?.seats ?? []).map { ($0.mapName, $0) }, uniquingKeysWith: { a, _ in a })
        let pieces = pieces(for: election)

        StackRoot(embedded: embedded) {
            // Wide screens (iPad, unfolded iPhone Duo): the electorate's details sit beside the map,
            // which stays usable and undimmed. Map and panel take half the screen each (on the Duo
            // that puts the divider on the fold). Narrow screens use a half-height sheet instead.
            GeometryReader { geo in
                let total = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
                HStack(spacing: 0) {
                    MapReader { proxy in
                        Map(position: $camera, interactionModes: [.pan, .zoom]) {
                            // In "Party vote %" mode, grey out the base map so a green or blue party's
                            // shading isn't lost against green land or blue sea. Town names stay on top.
                            if colorMode == .strength {
                                MapPolygon(coordinates: Self.greyWash)
                                    .foregroundStyle(Color(white: 0.9).opacity(0.88))
                                    .mapOverlayLevel(level: .aboveRoads)
                            }
                            ForEach(pieces) { piece in
                                let seat = seatsByMap[piece.seatName]
                                let isSelected = selectedSeat?.mapName == piece.seatName
                                MapPolygon(piece.polygon)
                                    .foregroundStyle(fill(for: seat))
                                    .stroke(isSelected ? Color.primary : Color.white.opacity(0.8),
                                            lineWidth: isSelected ? 2.5 : 0.6)
                            }
                            // Keep place names and road labels drawn on top of the electorate colours.
                            .mapOverlayLevel(level: .aboveRoads)

                            ForEach(visibleLabels(election)) { shape in
                                Annotation("", coordinate: shape.labelPoint.coordinate, anchor: .center) {
                                    Text(shape.name)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 2)
                                        .background(.black.opacity(0.55), in: .capsule)
                                        .allowsHitTesting(false)
                                }
                                .annotationTitles(.hidden)
                            }
                        }
                        .onMapCameraChange(frequency: .onEnd) { ctx in visibleRect = ctx.rect }
                        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                        // Dark-mode map labels (grey text, dark halo) disappear on party colours;
                        // light-mode labels have a white halo that stays readable on any fill.
                        .environment(\.colorScheme, .light)
                        .onTapGesture { point in
                            guard let coord = proxy.convert(point, from: .local),
                                  let election else { return }
                            let mp = MKMapPoint(coord)
                            if let shape = store.shapes(election.boundarySet).first(where: { $0.contains(mp) }) {
                                selectedSeat = seatsByMap[shape.name]
                            }
                        }
                    }
                    .safeAreaInset(edge: .top) {
                        VStack(spacing: 0) {
                            YearStrip()
                            if let election { CountingBanner(election: election) }
                        }
                        .background(.bar)
                    }
                    .safeAreaInset(edge: .bottom) { legend(election).padding(.bottom, 4) }
                    if sizeClass == .regular, let seat = selectedSeat, let election {
                        let share = dragShare ?? panelShare
                        sidePanel(seat, election)
                            .frame(width: max(300, total * share - geo.safeAreaInsets.trailing))
                            .overlay(alignment: .leading) { PanelDivider(total: total, share: share, dragShare: $dragShare, saved: $panelShare) }
                            .transition(.move(edge: .trailing))
                    }
                }
                .animation(.snappy, value: selectedSeat == nil)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { JurisdictionMenu() }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    colourMenu
                    placesMenu
                }
            }
            .searchable(text: $search, isPresented: $searching, prompt: "Search \(app.jurisdiction.seatWord)s")
            .searchSuggestions {
                if let election {
                    if matches(election).isEmpty, !search.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("No \(app.jurisdiction.seatWord)s match “\(search)”.").foregroundStyle(.secondary)
                    }
                    ForEach(matches(election)) { seat in
                        Button { pick(seat, in: election) } label: { SeatRow(seat: seat) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .onSubmit(of: .search) {
                if let election, let first = matches(election).first { pick(first, in: election) }
            }
            .sheet(item: Binding(get: { sizeClass == .regular ? nil : selectedSeat },
                                 set: { selectedSeat = $0 })) { seat in
                if let election {
                    NavigationStack { SeatDetailView(seat: seat, election: election, showsMiniMap: false) }
                        .presentationDetents([.medium, .large])
                }
            }
            .onChange(of: app.jurisdiction) { _, j in
                selectedSeat = nil
                camera = .region(Self.region(places(for: j)[0]))
            }
            .onAppear {
                guard !didFrameInitially else { return }
                didFrameInitially = true
                camera = .region(Self.region(places(for: app.jurisdiction)[0]))
            }
        }
    }

    /// Electorates whose name matches the search, names that start with it first.
    private func matches(_ election: Election) -> [Seat] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        return election.seats
            .filter { $0.name.localizedStandardContains(q) }
            .sorted { a, b in
                let ap = a.name.lowercased().hasPrefix(q.lowercased()), bp = b.name.lowercased().hasPrefix(q.lowercased())
                if ap != bp { return ap }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    /// Opens a searched-for electorate: zooms the map to it and shows its details.
    private func pick(_ seat: Seat, in election: Election) {
        searching = false
        search = ""
        if let shape = store.shapes(election.boundarySet).first(where: { $0.name == seat.mapName }) {
            let rect = shape.polygons.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
            // Pad it so the whole electorate shows with some of its neighbours around it.
            let pad = max(rect.size.width, rect.size.height) * 0.35
            var view = rect.insetBy(dx: -pad, dy: -pad)
            // On narrow screens the details sheet covers the lower two-thirds of the map, so keep the electorate
            // in the top third.
            if sizeClass != .regular { view.size.height *= 3 }
            withAnimation { camera = .rect(view) }
        }
        selectedSeat = seat
    }

    /// Electorate details beside the map on wide screens.
    private func sidePanel(_ seat: Seat, _ election: Election) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(seat.name).font(.title3.bold()).lineLimit(1)
                Spacer()
                Button("Close", systemImage: "xmark") { selectedSeat = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
            }
            .padding(.horizontal, 36).padding(.top, 16).padding(.bottom, 4)
            // Breathing room between the cards and the map (the divider / Duo fold).
            SeatDetailView(seat: seat, election: election, setsNavigationTitle: false, showsMiniMap: false)
                .padding(.horizontal, 16)
        }
        .id(seat.id)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .overlay(alignment: .leading) { Divider().ignoresSafeArea() }   // the grab handle sits on top (PanelDivider)
    }

    // MARK: Controls

    /// One menu for how electorates are coloured: by winner, or by a chosen party's vote share.
    private var colourMenu: some View {
        Menu {
            Button { colorMode = .winner } label: {
                if colorMode == .winner { Label("Winner", systemImage: "checkmark") } else { Text("Winner") }
            }
            Section("First-preference vote %") {
                ForEach(strengthChoices) { p in
                    Button { colorMode = .strength; strengthParty = p } label: {
                        if colorMode == .strength && strengthParty == p {
                            Label(p.name, systemImage: "checkmark")
                        } else {
                            Text(p.name)
                        }
                    }
                }
            }
        } label: {
            Label("Colour by", systemImage: colorMode == .winner ? "paintpalette" : "percent")
        }
    }

    private func places(for j: Jurisdiction) -> [Place] {
        statePlaces[j] ?? federalPlaces
    }

    /// Parties worth shading for the current election: anyone with 3%+ of the vote,
    /// plus "Coalition" where Liberal and National/LNP/CLP both stand.
    private var strengthChoices: [Party] {
        guard let election else { return [.ALP, .LIB, .GRN] }
        var list = election.summary.filter { $0.pct >= 3 && $0.party != .OTH }.map(\.party)
        if list.filter(Party.coalitionMembers.contains).count >= 2 {
            list.insert(.coalition, at: min(1, list.count))
        }
        return list
    }

    private var placesMenu: some View {
        Menu {
            ForEach(places(for: app.jurisdiction)) { place in
                Button(place.name) { withAnimation { camera = .region(Self.region(place)) } }
            }
        } label: {
            Label("Zoom to", systemImage: "scope")
        }
    }

    @ViewBuilder
    private func legend(_ election: Election?) -> some View {
        if let election {
            Group {
                if colorMode == .winner {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(election.summary.filter { $0.seats > 0 }.sorted { $0.seats > $1.seats }) { t in
                                HStack(spacing: 4) {
                                    RoundedRectangle(cornerRadius: 2).fill(t.party.color).frame(width: 12, height: 12)
                                    Text("\(t.party.name) \(t.seats)").font(.caption.weight(.medium))
                                }
                            }
                            let doubt = election.seats.filter(\.isInDoubt).count
                            if doubt > 0 {
                                SeatStatusLegendItem(title: "In doubt", count: doubt, color: .gray,
                                                     explanation: SeatStatusLegendItem.inDoubtText((election.seats.first?.commission ?? "electoral commission")))
                            }
                            let close = election.seats.filter(\.isTooClose).count
                            if close > 0 {
                                SeatStatusLegendItem(title: "Too close", count: close, color: Self.tooCloseColor,
                                                     explanation: SeatStatusLegendItem.tooCloseText((election.seats.first?.commission ?? "electoral commission")))
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                } else {
                    HStack(spacing: 6) {
                        Text("0%").font(.caption2)
                        LinearGradient(colors: [Color.gray.opacity(0.15), strengthParty.color],
                                       startPoint: .leading, endPoint: .trailing)
                            .frame(height: 10).clipShape(.capsule)
                        Text("60%+").font(.caption2)
                    }
                    .padding(.horizontal, 12)
                    .overlay(alignment: .top) {
                        Text("\(strengthParty.name) first-preference vote").font(.caption2).offset(y: -14)
                    }
                    .padding(.top, 12)
                }
            }
            .padding(.vertical, 8)
            .background(.regularMaterial, in: .rect(cornerRadius: 12))
            .padding(.horizontal)
        }
    }

    // MARK: Drawing

    /// Lighter than the grey for seats in doubt, so the two read differently.
    static let tooCloseColor = Color(white: 0.82).opacity(0.85)

    private func fill(for seat: Seat?) -> Color {
        guard let seat else { return Color.gray.opacity(0.2) }
        switch colorMode {
        case .winner:
            if seat.isTooClose { return Self.tooCloseColor }
            return (seat.winner?.party.color ?? .gray).opacity(0.8)
        case .strength:
            let share = seat.share(of: strengthParty)
            if share <= 0 { return Color.white.opacity(0.35) }
            return strengthParty.color.opacity(0.12 + 0.83 * min(share / 60, 1))
        }
    }

    /// Electorate names that are on screen and big enough at this zoom to hold their label.
    private func visibleLabels(_ election: Election?) -> [SeatShape] {
        guard let election, let rect = visibleRect else { return [] }
        let minWidth = rect.size.width * 0.12
        return store.shapes(election.boundarySet).filter { s in
            rect.contains(s.labelPoint) && s.labelRect.size.width >= minWidth
        }
    }

    private func pieces(for election: Election?) -> [MapPiece] {
        guard let election else { return [] }
        return store.shapes(election.boundarySet).flatMap { shape in
            shape.polygons.enumerated().map { i, p in
                MapPiece(id: "\(shape.name)#\(i)", seatName: shape.name, polygon: p)
            }
        }
    }

    /// A rectangle covering Australia and its surrounding seas, for the grey wash.
    private static let greyWash: [CLLocationCoordinate2D] = [
        .init(latitude: 5, longitude: 90), .init(latitude: 5, longitude: 175),
        .init(latitude: -55, longitude: 175), .init(latitude: -55, longitude: 90),
    ]

    private static func region(_ p: Place) -> MKCoordinateRegion {
        MKCoordinateRegion(center: .init(latitude: p.lat, longitude: p.lon),
                           span: .init(latitudeDelta: p.span, longitudeDelta: p.span * 1.2))
    }
}


/// The line between the map and the electorate panel: drag it to make the panel wider or narrower.
/// Snaps back to half (on the iPhone Duo, the fold) when released close to it.
private struct PanelDivider: View {
    let total: CGFloat
    let share: Double
    @Binding var dragShare: Double?
    @Binding var saved: Double
    @State private var startShare: Double?

    static let range = 0.3...0.7

    var body: some View {
        Capsule()
            .fill(dragShare == nil ? Color.secondary.opacity(0.6) : Color.accentColor)
            .frame(width: 5, height: 44)
            .frame(width: 28, alignment: .leading)  // easier to grab than the line itself
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .offset(x: -2)                          // over the panel: the map takes touches on its side
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { g in
                        let start = startShare ?? share
                        startShare = start
                        dragShare = min(max(start - g.translation.width / max(total, 1), Self.range.lowerBound), Self.range.upperBound)
                    }
                    .onEnded { _ in
                        var final = dragShare ?? share
                        if abs(final - 0.5) < 0.03 { final = 0.5 }
                        saved = final
                        dragShare = nil
                        startShare = nil
                    }
            )
            .onTapGesture(count: 2) { withAnimation(.snappy) { saved = 0.5 } }
            .accessibilityElement()
            .accessibilityLabel("Panel width")
            .accessibilityValue("\(Int((share * 100).rounded())) percent of the screen")
            .accessibilityAdjustableAction { dir in
                let step = dir == .increment ? 0.05 : -0.05
                saved = min(max(saved + step, Self.range.lowerBound), Self.range.upperBound)
            }
            .hoverEffect(.highlight)
    }
}
