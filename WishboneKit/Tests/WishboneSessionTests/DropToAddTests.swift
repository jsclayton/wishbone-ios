import Foundation
import TestSupport
import Testing
import WishboneAPI
import WishboneSession

/// A drop from another app starts an add, at the session model's seam, against the real server: what the search reads
/// from the dropped thing, and that nothing is made until Add. See "A drop from another app starts an add" in
/// `docs/spec.md`. Which targets take a drop, and the list that the form opens on, are the hosted `AddDropTests`.
@Suite("A drop from another app starts an add", .timeLimit(.minutes(2)))
@MainActor
final class DropToAddTests {
  typealias Route = NetworkConditioner.Route

  static let search = Route("POST", "/search")
  static let create = Route("POST", "/lists/{id}/items")

  let instance: Instance

  init() async throws {
    instance = try await Instance()
  }

  /// A device signed in as the person, with the first sync over.
  private func signedIn(as person: Fixture.Person) async throws -> SessionModel {
    let device = instance.device()
    await device.signIn(pasting: try await instance.loginLink(for: person))
    let session = try #require(device.session)
    try await untilInStep(session, as: person)
    return session
  }

  /// The search of the drop, as the Add screen starts it and takes its answer. The form to push, or nil.
  private func search(_ dropped: DroppedThing, in session: SessionModel, state: inout AddScreenState) async
    -> ItemDraft?
  {
    guard let started = state.startSearch(ofDrop: dropped) else { return nil }
    return state.searchEnded(started.id, with: await session.search(started.input))
  }

  /// A photo as a drop gives it: a small PNG, encoded as the app sends it.
  private func photo() throws -> Photo {
    try #require(
      Photo(file: try PhotoAddingTests.image(width: 64, height: 48, as: .png), untitled: PhotoAddingTests.untitled))
  }

  @Test(
    """
    A dropped text with a link searches its first link, a text with none its words, and a link its address. A dropped \
    image is searched as a photo. A drop of nothing that Wishbone can use starts no search
    """
  )
  func whatTheSearchReads() async throws {
    let first = try await StorePage(title: "Kite \(instance.builder.tag)", priceMinor: 2499)
    let second = try await StorePage(title: "Drum \(instance.builder.tag)", priceMinor: 900)
    let session = try await signedIn(as: try await instance.person("Robin"))
    var state = AddScreenState(text: "kept")

    // A text with two links: the first one, as a share reads it.
    let text = "Look at this! \(first.url.absoluteString) or maybe \(second.url.absoluteString)"
    let fromText = try #require(await search(.thing(.text(text)), in: session, state: &state))
    #expect(fromText.title == first.title)
    #expect(fromText.storeLink?.url.contains(first.url.path()) == true)
    let searched = try #require(instance.conditioner.requests.last { $0.isOn(Self.search) })
    let body = String(decoding: searched.body, as: UTF8.self)
    #expect(body.contains(first.url.absoluteString))
    #expect(!body.contains(second.url.absoluteString))
    #expect(first.reads == 1 && second.reads == 0)
    // A drop leaves the field's text as it is.
    #expect(state.text == "kept")

    // A link, as Safari drags it.
    let fromLink = try #require(await search(.thing(.link(second.url)), in: session, state: &state))
    #expect(fromLink.title == second.title)

    // A text with no link: its words.
    let fromWords = try #require(await search(.thing(.text("  A red kite  ")), in: session, state: &state))
    #expect(fromWords.title == "A red kite")

    // An image: a photo, sent to search as a file.
    let photo = try photo()
    let fromPhoto = try #require(await search(.thing(.photo(photo)), in: session, state: &state))
    #expect(fromPhoto.photo == photo)
    let searchedPhoto = try #require(instance.conditioner.requests.last { $0.isOn(Self.search) })
    #expect(searchedPhoto.headers["content-type"]?.hasPrefix("multipart/form-data") == true)
    #expect(searchedPhoto.body.range(of: photo.data) != nil)

    // Nothing that Wishbone can use: no search, and the screen stays as it was.
    let searches = instance.conditioner.requests.filter { $0.isOn(Self.search) }.count
    let before = state
    #expect(state.startSearch(ofDrop: .thing(.link(try #require(URL(string: "mailto:me@example.com"))))) == nil)
    #expect(state.startSearch(ofDrop: .thing(.text(" \n "))) == nil)
    #expect(state == before)
    // An image that the device couldn't read: no search, and the line says why.
    #expect(state.startSearch(ofDrop: .unreadablePhoto) == nil)
    #expect(state.phase == .unreadablePhoto)
    #expect(instance.conditioner.requests.filter { $0.isOn(Self.search) }.count == searches)
  }

  @Test("After a drop, the form is fixed to the list of the page, and the server has no new item until Add")
  func nothingIsMadeUntilAdd() async throws {
    let page = try await StorePage(title: "Lantern \(instance.builder.tag)", priceMinor: 1800)
    let person = try await instance.person("Robin")
    let books = try await instance.builder.list("Books", of: person)
    let session = try await signedIn(as: person)
    await until { session.list(id: books.id) != nil }
    var state = AddScreenState(fixedTo: books.id)

    var draft = try #require(await search(.thing(.link(page.url)), in: session, state: &state))
    #expect(draft.listID == books.id)
    #expect(draft.isFixedToList)

    // The drop and its search made nothing.
    #expect(!instance.conditioner.requests.contains { $0.isOn(Self.create) })
    #expect(try await person.signedIn().all("/lists/\(books.id)/items").isEmpty)

    // Add makes the item, on the page's list.
    guard case .added(let item) = await session.add(&draft) else {
      Issue.record("The add gave no item")
      return
    }
    let items = try await person.signedIn().all("/lists/\(books.id)/items")
    #expect(items.map { $0["id"].string } == [item.id])
    #expect(items.first?["title"].string == page.title)
  }
}
