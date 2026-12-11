import Foundation

/// 같은 Apple 계정의 iCloud 키-값 저장소로 장소·현재 프로필을 맞춥니다.
/// 비밀번호는 넣지 않습니다. 충돌은 장소·프로필마다 시각이 더 늦은 쪽이 이깁니다.
enum VenueCloudSync {
    static let packKey = "[로닌컨트롤]_cloud_pack"
    static let profileStampKey = "[로닌컨트롤]_profile_updatedAt"
    static let tombstoneKey = "[로닌컨트롤]_venue_tombstones"

    struct Tombstone: Codable, Equatable, Sendable {
        var id: UUID
        var deletedAt: Date
    }

    struct Pack: Codable, Equatable, Sendable {
        var venues: VenueBook
        var tombstones: [Tombstone]
        var profile: StudioProfile?
        var profileUpdatedAt: Date?
        var pushedAt: Date
    }

    struct MergeResult: Equatable, Sendable {
        var venues: VenueBook
        var tombstones: [Tombstone]
        var profile: StudioProfile?
        var profileUpdatedAt: Date?
        var changed: Bool
        var note: String
    }

    static var store: NSUbiquitousKeyValueStore { .default }

    static func loadLocalProfileStamp() -> Date {
        let raw = UserDefaults.standard.double(forKey: profileStampKey)
        guard raw > 0 else { return .distantPast }
        return Date(timeIntervalSince1970: raw)
    }

    static func saveLocalProfileStamp(_ date: Date) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: profileStampKey)
    }

    static func loadLocalTombstones() -> [Tombstone] {
        guard let data = UserDefaults.standard.data(forKey: tombstoneKey),
              let list = try? JSONDecoder().decode([Tombstone].self, from: data) else {
            return []
        }
        return list
    }

    static func saveLocalTombstones(_ list: [Tombstone]) {
        guard let data = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(data, forKey: tombstoneKey)
    }

    static func pullRemotePack() -> Pack? {
        _ = store.synchronize()
        guard let data = store.data(forKey: packKey) else { return nil }
        return try? JSONDecoder().decode(Pack.self, from: data)
    }

    @discardableResult
    static func pushPack(_ pack: Pack) -> Bool {
        guard let data = try? JSONEncoder().encode(pack) else { return false }
        // iCloud 키-값 저장소는 전체 약 1MB 한도가 있습니다.
        guard data.count < 900_000 else { return false }
        store.set(data, forKey: packKey)
        return store.synchronize()
    }

    static func makeLocalPack(
        venues: VenueBook,
        profile: StudioProfile,
        profileUpdatedAt: Date,
        tombstones: [Tombstone]
    ) -> Pack {
        Pack(
            venues: venues,
            tombstones: pruneTombstones(tombstones, keeping: venues),
            profile: profile,
            profileUpdatedAt: profileUpdatedAt,
            pushedAt: Date()
        )
    }

    /// 로컬과 구름 묶음을 장소 아이디 기준으로 합칩니다. 같은 아이디는 updatedAt 이 늦은 쪽을 씁니다.
    static func merge(local: Pack, remote: Pack?) -> MergeResult {
        guard let remote else {
            return MergeResult(
                venues: local.venues,
                tombstones: local.tombstones,
                profile: local.profile,
                profileUpdatedAt: local.profileUpdatedAt,
                changed: false,
                note: "구름에 아직 장소 묶음이 없습니다."
            )
        }

        let tombs = mergeTombstones(local.tombstones, remote.tombstones)
        let tombDates = Dictionary(uniqueKeysWithValues: tombs.map { ($0.id, $0.deletedAt) })

        var byId: [UUID: VenuePlace] = [:]
        for place in local.venues.places + remote.venues.places {
            if let deletedAt = tombDates[place.id], deletedAt >= place.updatedAt {
                continue
            }
            if let existing = byId[place.id] {
                if place.updatedAt > existing.updatedAt {
                    byId[place.id] = place
                }
            } else {
                byId[place.id] = place
            }
        }

        let places = byId.values.sorted { lhs, rhs in
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        let currentId = pickCurrentId(
            local: local.venues,
            remote: remote.venues,
            places: places
        )

        let mergedVenues = VenueBook(places: places, currentId: currentId)
        let (profile, stamp, profileChanged) = pickProfile(local: local, remote: remote)

        let venuesChanged = mergedVenues != local.venues
        let tombsChanged = tombs != local.tombstones
        let changed = venuesChanged || tombsChanged || profileChanged

        let note: String
        if !changed {
            note = "장소 묶음이 이미 같습니다."
        } else if venuesChanged {
            note = "iCloud에서 장소 \(places.count)곳을 맞췄습니다. 시선·배치·프리셋 포함, 늦은 시각 우선."
        } else if profileChanged {
            note = "iCloud에서 지금 쓰는 설정을 맞췄습니다."
        } else {
            note = "iCloud 삭제 기록을 맞췄습니다."
        }

        return MergeResult(
            venues: mergedVenues,
            tombstones: pruneTombstones(tombs, keeping: mergedVenues),
            profile: profile,
            profileUpdatedAt: stamp,
            changed: changed,
            note: note
        )
    }

    private static func mergeTombstones(_ a: [Tombstone], _ b: [Tombstone]) -> [Tombstone] {
        var map: [UUID: Date] = [:]
        for item in a + b {
            if let old = map[item.id] {
                map[item.id] = max(old, item.deletedAt)
            } else {
                map[item.id] = item.deletedAt
            }
        }
        return map.map { Tombstone(id: $0.key, deletedAt: $0.value) }
            .sorted { $0.deletedAt > $1.deletedAt }
    }

    private static func pruneTombstones(_ tombs: [Tombstone], keeping book: VenueBook) -> [Tombstone] {
        let live = Set(book.places.map(\.id))
        // 다시 저장된 장소의 묘비는 지웁니다. 너무 오래된 묘비는 90일만 남깁니다.
        let cutoff = Date().addingTimeInterval(-90 * 24 * 60 * 60)
        return tombs.filter { !live.contains($0.id) && $0.deletedAt >= cutoff }
    }

    private static func pickCurrentId(local: VenueBook, remote: VenueBook, places: [VenuePlace]) -> UUID? {
        let ids = Set(places.map(\.id))
        let localCurrent = local.currentId.flatMap { ids.contains($0) ? $0 : nil }
        let remoteCurrent = remote.currentId.flatMap { ids.contains($0) ? $0 : nil }
        switch (localCurrent, remoteCurrent) {
        case let (l?, r?) where l != r:
            let lDate = places.first(where: { $0.id == l })?.updatedAt ?? .distantPast
            let rDate = places.first(where: { $0.id == r })?.updatedAt ?? .distantPast
            return rDate >= lDate ? r : l
        case let (l?, nil):
            return l
        case let (nil, r?):
            return r
        case let (l?, r?) where l == r:
            return l
        default:
            return places.first?.id
        }
    }

    private static func pickProfile(local: Pack, remote: Pack) -> (StudioProfile?, Date?, Bool) {
        let localStamp = local.profileUpdatedAt ?? .distantPast
        let remoteStamp = remote.profileUpdatedAt ?? .distantPast
        if remoteStamp > localStamp, let profile = remote.profile {
            return (profile, remoteStamp, local.profile != profile || local.profileUpdatedAt != remoteStamp)
        }
        if let profile = local.profile {
            // 로컬이 더 늦거나 같으면 화면은 그대로 두고, 구름으로만 올립니다.
            return (profile, local.profileUpdatedAt, false)
        }
        if let profile = remote.profile {
            return (profile, remote.profileUpdatedAt, true)
        }
        return (nil, nil, false)
    }
}
