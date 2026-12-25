import StoreKit
import StoreKitTest
import XCTest
@testable import Library

/// The free version and Library Pro.
@MainActor
final class ProTests: XCTestCase {
    private final class StubShop: ProShop {
        /// In the list of what is owned.
        var isBought = false
        var answer = ProPurchase.bought
        var error: Error?
        var finishesRestoring = true
        private let news = AsyncStream<Bool>.makeStream()

        func price() async throws -> String {
            if let error { throw error }
            return "¥500"
        }

        func buy() async throws -> ProPurchase {
            if let error { throw error }
            if answer == .bought { isBought = true }
            return answer
        }

        func isOwned() async -> Bool { isBought }
        func restore() async throws -> Bool { finishesRestoring }
        func changes() -> AsyncStream<Bool> { news.stream }

        /// Outside of Library. The list may be behind.
        func change(to isBought: Bool, isListed: Bool = true) {
            if isListed { self.isBought = isBought }
            news.continuation.yield(isBought)
        }
    }

    private let suite = "ProTests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testTheOwnersLibraryIsPro() {
        XCTAssertEqual(Pro.edition, "personal")
        let pro = Pro.make()
        XCTAssertTrue(pro.isOn)
        XCTAssertTrue(pro.isPersonal)
        XCTAssertFalse(pro.isForSale)
        XCTAssertNil(pro.photoLimit)
    }

    /// "無料版として表示": the owner sees what others see, and can try to buy Pro and to restore it.
    func testTheOwnerSeesTheFreeVersion() async throws {
        let shop = StubShop()
        let pro = Pro(shop: shop, isPersonal: true, defaults: defaults)
        pro.start()
        XCTAssertTrue(pro.isOn)
        pro.showFreeVersion(true)
        XCTAssertFalse(pro.isOn)
        XCTAssertTrue(pro.isForSale)
        XCTAssertEqual(pro.photoLimit, 500)
        await pro.restore()
        XCTAssertFalse(pro.isOn, "nothing was bought")
        await pro.buy()
        XCTAssertTrue(pro.isOn)
        XCTAssertTrue(Pro(shop: shop, isPersonal: true, defaults: defaults).isOn, "also at the next start")

        pro.showFreeVersion(false)
        XCTAssertTrue(pro.isOn)
        XCTAssertFalse(pro.isForSale)
        XCTAssertNil(pro.photoLimit)

        // Turned on again, it is as if Library had been installed again: what was bought has to be restored.
        pro.showFreeVersion(true)
        let next = Pro(shop: shop, isPersonal: true, defaults: defaults)
        next.start()
        XCTAssertFalse(next.isOn)
        await next.restore()
        XCTAssertTrue(next.isOn)
        XCTAssertEqual(next.notice?.title, String(localized: "購入を復元しました"))

        // Others have no such switch.
        let others = Pro(shop: StubShop(), defaults: defaults)
        XCTAssertFalse(others.showsFreeVersion)
        others.showFreeVersion(true)
        XCTAssertFalse(others.showsFreeVersion)
    }

    func testItIsBoughtOnceAndKept() async throws {
        let shop = StubShop()
        let pro = Pro(shop: shop, defaults: defaults)
        XCTAssertFalse(pro.isOn)
        XCTAssertEqual(pro.photoLimit, 500)
        await pro.loadPrice()
        XCTAssertEqual(pro.price, "¥500")
        await pro.buy()
        XCTAssertTrue(pro.isOn)
        XCTAssertNil(pro.photoLimit)
        XCTAssertNil(pro.notice)

        // The next time it is Pro before the App Store answers, and stays so until it was given back.
        let next = Pro(shop: shop, defaults: defaults)
        XCTAssertTrue(next.isOn)
        next.start()
        shop.change(to: false)
        await waitUntil("the refund counts") { !next.isOn }
        XCTAssertFalse(Pro(shop: shop, defaults: defaults).isOn)
    }

    func testAPurchaseSomeoneElseHasToAgreeTo() async throws {
        let shop = StubShop()
        shop.answer = .awaitingApproval
        let pro = Pro(shop: shop, defaults: defaults)
        pro.start()
        await pro.buy()
        XCTAssertFalse(pro.isOn)
        XCTAssertTrue(pro.isAwaitingApproval)
        shop.change(to: true, isListed: false)
        await waitUntil("the purchase counts") { pro.isOn }
        XCTAssertFalse(pro.isAwaitingApproval)
        await pro.restore()
        XCTAssertTrue(pro.isOn, "also while the list of what is owned does not have it yet")
        XCTAssertEqual(pro.notice?.title, String(localized: "購入を復元しました"))
        shop.change(to: false)
        await waitUntil("the refund counts") { !pro.isOn }
    }

    func testNothingIsBoughtWhenItFailsOrIsCancelled() async throws {
        let shop = StubShop()
        let pro = Pro(shop: shop, defaults: defaults)
        shop.answer = .cancelled
        await pro.buy()
        XCTAssertFalse(pro.isOn)
        XCTAssertNil(pro.notice)
        shop.error = ProShopError.notForSale
        await pro.loadPrice()
        XCTAssertNil(pro.price)
        await pro.buy()
        XCTAssertFalse(pro.isOn)
        XCTAssertNotNil(pro.notice)
        XCTAssertFalse(pro.isBusy)
    }

    func testRestoringAPurchase() async throws {
        let shop = StubShop()
        let pro = Pro(shop: shop, defaults: defaults)
        shop.finishesRestoring = false
        await pro.restore()
        XCTAssertNil(pro.notice, "it was cancelled")
        shop.finishesRestoring = true
        await pro.restore()
        XCTAssertEqual(pro.notice?.title, String(localized: "購入を復元できませんでした"), "nothing was bought")
        shop.isBought = true
        await pro.restore()
        XCTAssertTrue(pro.isOn)
        XCTAssertEqual(pro.notice?.title, String(localized: "購入を復元しました"))

        // Usually it does not come to that: installed again, Library asks what was bought when it starts.
        defaults.removePersistentDomain(forName: suite)
        let again = Pro(shop: shop, defaults: defaults)
        XCTAssertFalse(again.isOn)
        again.start()
        await waitUntil("it is Pro again") { again.isOn }
        XCTAssertNil(again.notice)
    }

    // MARK: - 500 photos

    private func picture(_ number: Int) -> Data {
        SampleMedia.jpeg(SampleMedia.frame(0, of: 1, size: CGSize(width: 60, height: 40), hue: 0.2 * CGFloat(number)))
    }

    private func addPhotos(_ count: Int, to library: LibraryStore) throws {
        let inbox = try XCTUnwrap(library.inboxFolderID)
        let info = ImageFileInfo(pixelWidth: 40, pixelHeight: 30, typeIdentifier: "public.jpeg", captureDate: nil)
        let photos = (0..<count).map { _ in PhotoFiles.Stored(fileName: UUID().uuidString + ".jpg", info: info, fileSize: 1) }
        XCTAssertTrue(library.addPhotos(photos, to: inbox))
    }

    func testOnlyPhotosKeptInLibraryCount() throws {
        let library = try makeMemoryStore()
        XCTAssertEqual(library.room, .max)
        library.photoLimit = 5
        try addPhotos(3, to: library)
        XCTAssertEqual(library.room, 2)
        let linked = Photo(folderID: UUID(), fileName: "", addedAt: .now, takenAt: .now, pixelWidth: 1, pixelHeight: 1, fileSize: 0)
        linked.isOnline = true
        library.context.insert(linked)
        XCTAssertEqual(library.keptPhotos, 3)
        XCTAssertEqual(library.room, 2)
        // More than the limit, as after Pro was given back: nothing is taken away.
        try addPhotos(4, to: library)
        XCTAssertEqual(library.keptPhotos, 7)
        XCTAssertEqual(library.room, 0)
    }

    func testABackupThatDoesNotFitIsNotRestored() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try makeMemoryStore()
        try LibraryPaths.prepare()
        let picture = directory.appending(path: "a.jpg")
        try self.picture(0).write(to: picture)
        let inbox = try XCTUnwrap(source.inboxFolderID)
        let stored = try (0..<3).map { _ in try PhotoFiles.adopt(picture, move: false) }
        XCTAssertTrue(source.addPhotos(stored, to: inbox))
        defer { LibraryStore.removeAdopted(stored) }
        let backup = directory.appending(path: "backup.zip")
        try BackupService.write(LibraryStore.backupManifest(of: source.container, appVersion: "test"), to: backup) { _ in }

        XCTAssertThrowsError(try BackupService.read(at: backup, skipping: [], room: 2) { _ in }) { error in
            XCTAssertEqual(error as? BackupError, .noRoom(photos: 3, room: 2))
        }
        // One of them is here already.
        let known = try XCTUnwrap(source.photos(in: inbox).first?.id)
        let restored = try BackupService.read(at: backup, skipping: [known], room: 2) { _ in }
        XCTAssertEqual(restored.photos.count, 2)
        for photo in restored.photos { PhotoFiles.remove(fileName: photo.fileName, editedFileName: photo.editedFileName) }
    }

    func testSharedPhotosWithoutRoomWait() async throws {
        let library = try makeMemoryStore()
        library.photoLimit = 2
        let inbox = try XCTUnwrap(library.inboxFolderID)
        SharedInbox.pendingFiles().forEach { try? FileManager.default.removeItem(at: $0) }
        for number in 0..<3 { try await SharedInbox.keep(try SharedInbox.copy(picture(number))) }
        library.importSharedInbox()
        await waitUntil("two of them are in Library") { library.keptPhotos == 2 && SharedInbox.pendingFiles().count == 1 }
        XCTAssertEqual(library.alert?.leadsToPro, true)

        // It is told once, and brought in when there is room.
        library.alert = nil
        library.importSharedInbox()
        await waitUntil("it has looked again") { !library.isImportingInbox }
        XCTAssertNil(library.alert)
        XCTAssertEqual(library.keptPhotos, 2)
        library.photoLimit = nil
        library.importSharedInbox()
        await waitUntil("the third one is in Library, too") { library.keptPhotos == 3 && SharedInbox.pendingFiles().isEmpty }
        library.photos(in: inbox).forEach { PhotoFiles.remove(fileName: $0.fileURL.lastPathComponent, editedFileName: nil) }
    }

    // MARK: - The App Store

    /// Against the App Store in Xcode's place, which sells what Pro.storekit says. The simulators with iOS 26.4 and later
    /// do not take that file from `xcodebuild` (Apple's FB22237318), so CI runs this one with an older iOS.
    func testBuyingInTheAppStoreAndGivingItBack() async throws {
        let session = try SKTestSession(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "Pro", withExtension: "storekit")))
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }

        let isForSale = try await !Product.products(for: [Pro.productID]).isEmpty
        if #available(iOS 26.4, *) { try XCTSkipUnless(isForSale, "nothing is for sale in this simulator") }
        XCTAssertTrue(isForSale)
        let shop = AppStoreShop()
        let before = await shop.isOwned()
        XCTAssertFalse(before)
        let price = try await shop.price()
        XCTAssertTrue(price.contains("500"), price)
        let pro = Pro(shop: shop, defaults: defaults)
        pro.start()
        await pro.buy()
        XCTAssertNil(pro.notice)
        XCTAssertTrue(pro.isOn)
        // What the next start goes by.
        var isListed = false
        for _ in 0..<50 where !isListed {
            isListed = await shop.isOwned()
            if !isListed { try await Task.sleep(for: .milliseconds(100)) }
        }
        XCTAssertTrue(isListed)
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        await waitUntil("the refund counts") { !pro.isOn }
    }
}
