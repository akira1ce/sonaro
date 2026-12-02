import XCTest
@testable import Sonaro

final class PlaybackRestoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "PlaybackRestoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private var song: Song {
        Song(id: 123, name: "Last song", artists: [], album: nil, durationMs: 200_000)
    }

    @MainActor
    func testRestoresLastSongWithoutLoadingOrPlaying() throws {
        defaults.set(try JSONEncoder().encode(song), forKey: "player.lastSong.1")
        let player = PlayerManager(defaults: defaults) { _, _ in
            XCTFail("Restoring the selection must not request audio")
            throw APIError.noPlayableURL
        }
        player.restorePlayback(for: 1)
        XCTAssertEqual(player.currentSong, song)
        XCTAssertEqual(player.currentTime, 0)
        XCTAssertEqual(player.duration, 200)
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.isLoading)
    }

    @MainActor
    func testLastSongSurvivesReopeningAndDoesNotLeakToAnotherAccount() async {
        let first = PlayerManager(defaults: defaults) { _, _ in
            throw APIError.noPlayableURL
        }
        first.restorePlayback(for: 1)
        first.play(song)
        while first.isLoading { await Task.yield() }
        first.resetPlayback()
        let reopened = PlayerManager(defaults: defaults)
        reopened.restorePlayback(for: 1)
        XCTAssertEqual(reopened.currentSong, song)
        reopened.restorePlayback(for: 2)
        XCTAssertNil(reopened.currentSong)
        reopened.restorePlayback(for: 1)
        XCTAssertEqual(reopened.currentSong, song)
    }

    @MainActor
    func testPlayButtonLoadsRestoredSongAgain() async throws {
        defaults.set(try JSONEncoder().encode(song), forKey: "player.lastSong.1")
        let player = PlayerManager(defaults: defaults) { id, _ in
            XCTAssertEqual(id, 123)
            throw APIError.noPlayableURL
        }
        player.restorePlayback(for: 1)
        player.togglePlayPause()
        XCTAssertTrue(player.isLoading)
        while player.isLoading { await Task.yield() }
        XCTAssertEqual(player.errorMessage, APIError.noPlayableURL.errorDescription)
        XCTAssertEqual(player.currentSong, song)
    }

    @MainActor
    func testQueueAndSelectedIndexSurviveReopeningAndSkipping() async {
        let songs = [
            Song(id: 1, name: "First", artists: [], album: nil, durationMs: 100_000),
            song,
            Song(id: 3, name: "Third", artists: [], album: nil, durationMs: 100_000)
        ]
        let first = PlayerManager(defaults: defaults) { _, _ in throw APIError.noPlayableURL }
        first.restorePlayback(for: 1)
        first.play(songs, startAt: 1)
        while first.isLoading { await Task.yield() }

        let reopened = PlayerManager(defaults: defaults) { _, _ in throw APIError.noPlayableURL }
        reopened.restorePlayback(for: 1)
        XCTAssertEqual(reopened.queue, songs)
        XCTAssertEqual(reopened.currentIndex, 1)
        XCTAssertTrue(reopened.hasPrevious)
        XCTAssertTrue(reopened.canGoNext)
        XCTAssertFalse(reopened.isPlaying)
        reopened.next()
        while reopened.isLoading { await Task.yield() }

        let again = PlayerManager(defaults: defaults) { _, _ in throw APIError.noPlayableURL }
        again.restorePlayback(for: 1)
        XCTAssertEqual(again.queue, songs)
        XCTAssertEqual(again.currentIndex, 2)
        again.previous()
        while again.isLoading { await Task.yield() }
        XCTAssertEqual(again.currentSong, song)
    }

    @MainActor
    func testInvalidQueueIndexDoesNotRestoreAnInvalidSelection() {
        let record = #"{"queue":[{"id":123,"name":"Last song","duration":200000}],"currentIndex":4}"#
        defaults.set(Data(record.utf8), forKey: "player.queue.1")
        let player = PlayerManager(defaults: defaults)
        player.restorePlayback(for: 1)
        XCTAssertTrue(player.queue.isEmpty)
        XCTAssertNil(player.currentSong)
    }

    @MainActor
    func testCorruptRecordDoesNotPreventOpeningPlayer() {
        defaults.set(Data("broken".utf8), forKey: "player.lastSong.1")
        let player = PlayerManager(defaults: defaults)
        player.restorePlayback(for: 1)
        XCTAssertNil(player.currentSong)
        XCTAssertFalse(player.isPlaying)
    }
}
