import Foundation

/// Every route of the API that the client calls. The contract test holds each one against the copy of the server's
/// OpenAPI document, so a route that is not here is a route that the app doesn't call. See ADR 0004.
public enum Route: String, Sendable, CaseIterable {
  case health
  case redeemLoginLink
  case versions
  case me
  case updateMe
  case updateUser
  case users
  case createUser
  case user
  case groups
  case group
  case groupUsers
  case addGroupUser
  case groupGroups
  case createGroup
  case updateGroup
  case deleteGroup
  case removeGroupUser
  case addGroupGroup
  case removeGroupGroup
  case occasions
  case occasion
  case occasionGroups
  case lists
  case createList
  case list
  case listRecipients
  case updateList
  case deleteList
  case leaveList
  case listItems
  case item
  case invitations
  case invitation
  case acceptInvitation
  case declineInvitation
  case createInvitation
  case gifts
  case gift
  case updateGift
  case unclaimGift
  case acknowledgeGift
  case restoreGift
  case claim
  case blockedStores
  case blockStore
  case unblockStore
  case revokeCurrentSession
  case confirmProfile
  case uploadImage
  case search
  case createItem
  case updateItem
  case deleteItem
  case addStoreLink
  case updateStoreLink
  case deleteStoreLink
  case refreshPrices

  public var method: String {
    switch self {
    case .health, .versions, .me, .users, .user, .groups, .group, .groupUsers, .groupGroups, .occasions,
      .occasion, .occasionGroups, .lists, .list, .listRecipients, .listItems, .item, .invitations, .invitation,
      .gifts, .gift, .blockedStores:
      "GET"
    case .redeemLoginLink, .confirmProfile, .uploadImage, .blockStore, .claim, .search, .createItem, .acknowledgeGift,
      .restoreGift, .acceptInvitation, .addStoreLink, .refreshPrices, .createList, .createInvitation, .createUser,
      .addGroupUser, .createGroup, .addGroupGroup:
      "POST"
    case .updateMe, .updateUser, .updateGift, .updateList, .updateItem, .updateStoreLink, .updateGroup: "PATCH"
    case .revokeCurrentSession, .unblockStore, .leaveList, .unclaimGift, .deleteList, .declineInvitation, .deleteItem,
      .deleteStoreLink, .deleteGroup, .removeGroupUser, .removeGroupGroup:
      "DELETE"
    }
  }

  /// Whether a request on the route is a write: anything but a `GET`.
  public var isWrite: Bool {
    method != "GET"
  }

  /// The path template under `/api/v2`, as the server's route table writes it.
  public var template: String {
    switch self {
    case .health: "/health"
    case .redeemLoginLink: "/login-links/redeem"
    case .versions: "/versions"
    case .me, .updateMe: "/users/me"
    case .users, .createUser: "/users"
    case .user, .updateUser: "/users/{id}"
    case .groups, .createGroup: "/groups"
    case .group, .updateGroup, .deleteGroup: "/groups/{id}"
    case .groupUsers, .addGroupUser: "/groups/{id}/users"
    case .removeGroupUser: "/groups/{id}/users/{user_id}"
    case .groupGroups, .addGroupGroup: "/groups/{id}/groups"
    case .removeGroupGroup: "/groups/{id}/groups/{group_id}"
    case .occasions: "/occasions"
    case .occasion: "/occasions/{id}"
    case .occasionGroups: "/occasions/{id}/groups"
    case .lists, .createList: "/lists"
    case .list, .updateList, .deleteList: "/lists/{id}"
    case .listRecipients: "/lists/{id}/recipients"
    case .leaveList: "/lists/{id}/recipients/{user_id}"
    case .listItems, .createItem: "/lists/{id}/items"
    case .item, .updateItem, .deleteItem: "/items/{id}"
    case .invitations: "/invitations"
    case .invitation, .declineInvitation: "/invitations/{id}"
    case .acceptInvitation: "/invitations/{id}/accept"
    case .createInvitation: "/lists/{id}/invitations"
    case .gifts: "/gifts"
    case .gift, .updateGift, .unclaimGift: "/gifts/{id}"
    case .acknowledgeGift: "/gifts/{id}/acknowledge"
    case .restoreGift: "/gifts/{id}/restore"
    case .claim: "/items/{id}/gifts"
    case .blockedStores, .blockStore: "/blocked-stores"
    case .unblockStore: "/blocked-stores/{id}"
    case .revokeCurrentSession: "/users/me/sessions/current"
    case .confirmProfile: "/users/me/confirm-profile"
    case .uploadImage: "/images"
    case .search: "/search"
    case .addStoreLink: "/items/{id}/store-links"
    case .updateStoreLink, .deleteStoreLink: "/items/{id}/store-links/{store_link_id}"
    case .refreshPrices: "/items/{id}/refresh-prices"
    }
  }

  /// Whether the route is for anyone, signed in or not. A request on such a route never carries the token. So a
  /// redeem never has an `Authorization` header, and the server never revokes a session that the app holds.
  public var isPublic: Bool {
    switch self {
    case .health, .redeemLoginLink: true
    case .versions, .updateMe, .updateUser, .users, .user, .groups, .group, .groupUsers, .groupGroups, .occasions,
      .occasion,
      .occasionGroups, .lists, .list, .listRecipients, .listItems, .item, .invitations, .invitation, .gifts, .gift,
      .updateGift, .unclaimGift, .acknowledgeGift, .restoreGift, .claim, .blockedStores, .blockStore, .unblockStore,
      .leaveList, .revokeCurrentSession, .confirmProfile,
      .uploadImage, .me, .search, .createItem, .updateList, .deleteList, .acceptInvitation, .declineInvitation,
      .updateItem, .deleteItem, .addStoreLink, .updateStoreLink, .deleteStoreLink, .refreshPrices, .createList,
      .createInvitation, .createUser, .addGroupUser, .createGroup, .updateGroup, .deleteGroup, .removeGroupUser,
      .addGroupGroup, .removeGroupGroup:
      false
    }
  }

  /// The query parameters that the client sends on the route. A request never carries another one: the client
  /// drops a parameter that is not here, so every filter that the client uses must be.
  ///
  /// `GET /versions` has none, and never gets one: the server refuses that route with any query parameter.
  public var queryParameters: [String] {
    switch self {
    // The two filters give the memberships: the users in a group with nesting, and the users of an occasion.
    case .users: Self.paging + ["group_id", "occasion_id"]
    // The item's filter gives the gifts on one item, after a claim that the server says it has already.
    case .gifts: Self.paging + ["item_id"]
    case .groups, .groupUsers, .groupGroups, .occasions, .occasionGroups, .lists, .listRecipients, .listItems,
      .invitations, .blockedStores:
      Self.paging
    case .health, .redeemLoginLink, .versions, .updateMe, .updateUser, .user, .group, .occasion, .list, .item,
      .invitation, .gift,
      .updateGift, .unclaimGift, .acknowledgeGift, .restoreGift, .claim, .blockStore, .unblockStore, .leaveList,
      .revokeCurrentSession,
      .confirmProfile, .uploadImage, .me,
      .search, .createItem, .updateList, .deleteList, .acceptInvitation, .declineInvitation, .updateItem, .deleteItem,
      .addStoreLink, .updateStoreLink, .deleteStoreLink, .refreshPrices, .createList, .createInvitation, .createUser,
      .addGroupUser, .createGroup, .updateGroup, .deleteGroup, .removeGroupUser, .addGroupGroup, .removeGroupGroup:
      []
    }
  }

  /// What every collection takes: the size of a page, and the place of the next one.
  private static let paging = ["limit", "cursor"]

  /// The headers that the client sends on the route, beyond the ones that every request has (`User-Agent`,
  /// `Accept`, and `Authorization` and `Content-Type` where they apply).
  public var sentHeaders: [String] {
    switch self {
    case .versions: ["If-None-Match"]
    // A key makes the time zone report safe to send once more after a lost connection.
    case .updateMe: ["Idempotency-Key"]
    // A key makes a block safe to send once more after a lost connection. An unblock is a `DELETE`, which is safe
    // already.
    case .blockStore: ["Idempotency-Key"]
    // A key makes a claim safe to send once more after a lost connection: the server makes the gift once. It
    // never makes a claim an unsent change.
    case .claim: ["Idempotency-Key"]
    // A key makes a restore safe to send once more after a lost connection: the server's first answer comes again,
    // where a second restore would be a 404.
    case .restoreGift: ["Idempotency-Key"]
    // A search's key makes a resend after a lost connection read nothing again. The add's key is the add form's own,
    // so a second Add after a lost answer adds the item once. An upload of a file has a key of its own too, kept by
    // the form or by its unsent change, so a resend uploads the photo once. A download of a store's image sends none.
    case .search, .createItem, .uploadImage: ["Idempotency-Key"]
    // Add link and Refresh prices wait for the server, which reads the store's pages. The client's one resend after a
    // lost connection reuses the key, so it reads nothing again. Add link keeps its key across taps too, while the
    // item and the address stay the same and nothing was added, so a second tap after a lost answer adds the link
    // once. Refresh prices takes a new key on each tap: a second Refresh on purpose reads the pages again.
    case .addStoreLink, .refreshPrices: ["Idempotency-Key"]
    // New user waits for the server. Its key is the form's own, so a second Save after a lost answer makes one user.
    // Each add to a group that follows it has a key of its own, for the client's one resend.
    case .createUser, .addGroupUser: ["Idempotency-Key"]
    // The admin's other writes to groups wait for the server too. New group keeps its key across taps, while the
    // name stays the same, so a second Save after a lost answer makes one group. An add of a group inside another
    // has a key of its own, for the client's one resend. A rename and the deletes are safe to send again as they
    // are, so they send none.
    case .createGroup, .addGroupGroup: ["Idempotency-Key"]
    // An unsent change keeps its key, so a resend after a lost connection, or in a later sync, is the same write.
    // A create of a list is an unsent change too: its key makes a resend after a lost answer make one list. So is an
    // invitation: a resend makes one invitation, and a withdraw is a decline's route.
    // An edit of a profile is an unsent change too.
    case .updateGift, .unclaimGift, .acknowledgeGift, .updateList, .deleteList, .acceptInvitation, .updateUser,
      .declineInvitation, .updateItem, .deleteItem, .updateStoreLink, .deleteStoreLink, .createList, .createInvitation:
      ["Idempotency-Key"]
    case .health, .redeemLoginLink, .users, .user, .groups, .group, .groupUsers, .groupGroups, .occasions, .occasion,
      .occasionGroups, .lists, .list, .listRecipients, .listItems, .item, .invitations, .invitation, .gifts, .gift,
      .blockedStores, .unblockStore, .leaveList, .revokeCurrentSession, .confirmProfile, .me, .updateGroup,
      .deleteGroup,
      .removeGroupUser, .removeGroupGroup:
      []
    }
  }

  /// The fields of the JSON body that the client sends. `POST /images` sends the bytes of a file, not JSON.
  public var sentFields: [String] {
    switch self {
    case .redeemLoginLink: fields(of: RedeemBody.CodingKeys.self)
    case .updateMe, .updateUser: fields(of: UserChanges.CodingKeys.self, nested: ["birthday": PartialDate.fields])
    case .blockStore: fields(of: BlockStoreBody.CodingKeys.self)
    case .createUser: fields(of: NewUser.CodingKeys.self, nested: ["birthday": PartialDate.fields])
    case .addGroupUser: fields(of: AddGroupUserBody.CodingKeys.self)
    case .createGroup, .updateGroup: fields(of: GroupName.CodingKeys.self)
    case .addGroupGroup: fields(of: AddGroupGroupBody.CodingKeys.self)
    case .claim: fields(of: ClaimBody.CodingKeys.self)
    case .updateGift: fields(of: GiftChanges.CodingKeys.self)
    case .updateList: fields(of: ListChanges.CodingKeys.self)
    case .createList: fields(of: NewList.CodingKeys.self)
    case .createInvitation: fields(of: NewInvitation.CodingKeys.self)
    case .updateItem: fields(of: ItemChanges.CodingKeys.self)
    case .addStoreLink: fields(of: AddStoreLinkBody.CodingKeys.self)
    case .updateStoreLink: fields(of: StoreLinkChanges.CodingKeys.self)
    case .acknowledgeGift: fields(of: AcknowledgeBody.CodingKeys.self)
    // A search sends a form, not JSON: its one field is the text, or the photo.
    case .search: ["text", "image"]
    case .createItem:
      fields(of: NewItem.CodingKeys.self, lists: ["store_links": fields(of: NewStoreLink.CodingKeys.self)])
    // An upload sends the bytes of a file, or JSON with the address of one for the server to download.
    case .uploadImage: fields(of: DownloadBody.CodingKeys.self)
    case .health, .versions, .users, .user, .groups, .group, .groupUsers, .groupGroups, .occasions, .occasion,
      .occasionGroups, .lists, .list, .listRecipients, .listItems, .item, .invitations, .invitation, .gifts, .gift,
      .blockedStores, .unblockStore, .leaveList, .revokeCurrentSession, .confirmProfile, .me, .unclaimGift,
      .restoreGift, .deleteList, .acceptInvitation, .declineInvitation, .deleteItem, .deleteStoreLink, .refreshPrices,
      .deleteGroup, .removeGroupUser, .removeGroupGroup:
      []
    }
  }

  /// The fields that the client reads from the route's answer, as key paths. A route whose answer has no body
  /// (a 204) has none.
  public var decodedFields: [String] {
    switch self {
    case .health: Health.fields
    case .redeemLoginLink: RedeemedLoginLink.fields
    case .versions: VersionsBody.fields
    case .me, .updateMe, .updateUser, .user, .confirmProfile, .createUser, .addGroupUser: User.fields
    case .uploadImage: ImageSummary.fields
    case .users: Page<VersionedRow<User>>.fields
    case .groups: Page<VersionedRow<Group>>.fields
    // Adding a group inside another answers with the inner group.
    case .group, .createGroup, .updateGroup, .addGroupGroup: Group.fields
    case .occasions: Page<VersionedRow<Occasion>>.fields
    case .occasion: Occasion.fields
    // A membership is read for its IDs only.
    case .groupUsers, .groupGroups, .occasionGroups: Page<Member>.fields
    case .lists: Page<VersionedRow<ListResource>>.fields
    case .list, .updateList, .acceptInvitation, .createList: ListResource.fields
    case .listRecipients: Page<VersionedRow<Recipient>>.fields
    case .listItems: Page<VersionedRow<Item>>.fields
    case .item, .createItem, .updateItem, .refreshPrices: Item.fields
    case .addStoreLink, .updateStoreLink: StoreLink.fields
    case .search: SearchBody.fields
    case .invitations: Page<VersionedRow<Invitation>>.fields
    case .invitation, .createInvitation: Invitation.fields
    case .gifts: Page<VersionedRow<Gift>>.fields
    case .gift, .updateGift, .acknowledgeGift, .claim: Gift.fields
    case .blockedStores: Page<VersionedRow<BlockedStore>>.fields
    case .blockStore: BlockedStore.fields
    case .revokeCurrentSession, .unblockStore, .leaveList, .unclaimGift, .restoreGift, .deleteList,
      .declineInvitation, .deleteItem, .deleteStoreLink, .deleteGroup, .removeGroupUser, .removeGroupGroup:
      NoContent.fields
    }
  }
}

/// One request: a route, with what fills its path template, its query, its body, and its `If-None-Match`.
struct Endpoint<Response: Model>: Sendable {
  let route: Route
  var parameters: [String: String] = [:]
  var query: [URLQueryItem] = []
  var body: (any Encodable & Sendable)?

  /// The bytes of a file, as the body, for a route that takes a file and not JSON.
  var file: Data?

  /// The fields of a `multipart/form-data` body, for a route that takes a form and not JSON.
  var form: [FormField]?

  /// The `ETag` of an earlier answer of the route. The server then answers 304, with no body, when its answer
  /// would be that one again. Only `GET /versions` takes it.
  var ifNoneMatch: String?

  /// The `Idempotency-Key` of a write. A repeat of the write with the same key gets the first answer again, and
  /// the server does no work again. So the client may send a write with a key once more when its connection was
  /// lost. Each write has its own key, made with the endpoint, and its repeat has the same one.
  var idempotencyKey: String?

  /// The path under `/api/v2`, with each parameter in its place.
  var path: String {
    parameters.reduce(route.template) { path, parameter in
      // An ID is an opaque string, so it is encoded as one part of a path.
      let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))
      let value = parameter.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? parameter.value
      return path.replacingOccurrences(of: "{\(parameter.key)}", with: value)
    }
  }
}

/// The body of a redeem. A native app asks for a bearer session, which puts the token in the answer.
struct RedeemBody: Encodable, Sendable {
  let token: String
  let session = "bearer"

  enum CodingKeys: String, CodingKey, CaseIterable {
    case token
    case session
  }
}

extension Endpoint where Response == Health {
  static var health: Endpoint {
    Endpoint(route: .health)
  }
}

extension Endpoint where Response == RedeemedLoginLink {
  static func redeem(_ link: LoginLink) -> Endpoint {
    Endpoint(route: .redeemLoginLink, body: RedeemBody(token: link.token))
  }
}

/// The body of `PATCH /users/{id}` and `PATCH /users/me`: a merge patch, so a field that is absent doesn't change,
/// and `null` clears a field that can be cleared. The app sets the time zone, at the profile gate the profile's
/// fields, and on the profile screen one field at a time. The journal keeps it as this same JSON.
public struct UserChanges: Codable, Sendable, Equatable {
  /// The first name. It can't be cleared.
  public var name: String?

  /// The last name. `.some(nil)` clears it.
  public var lastName: String??

  /// The birthday, with its year or with none. It can't be cleared, so a birthday with no year sends the year as
  /// `null`: a merge patch would otherwise keep the year that the server has.
  public var birthday: PartialDate?

  /// The ID of an uploaded image to use as the avatar. `.some(nil)` removes the avatar.
  public var avatarImageID: String??

  /// Markdown that givers see. `.some(nil)` clears it.
  public var goodToKnow: String??

  /// The IANA time zone.
  public var timezone: String?

  public init(
    name: String? = nil,
    lastName: String?? = nil,
    birthday: PartialDate? = nil,
    avatarImageID: String?? = nil,
    goodToKnow: String?? = nil,
    timezone: String? = nil
  ) {
    self.name = name
    self.lastName = lastName
    self.birthday = birthday
    self.avatarImageID = avatarImageID
    self.goodToKnow = goodToKnow
    self.timezone = timezone
  }

  /// Whether the patch changes nothing.
  public var isEmpty: Bool {
    self == UserChanges()
  }

  enum CodingKeys: String, CodingKey, CaseIterable {
    case name
    case lastName = "last_name"
    case birthday
    case avatarImageID = "avatar_image_id"
    case goodToKnow = "good_to_know"
    case timezone
  }

  private enum BirthdayKeys: String, CodingKey {
    case month
    case day
    case year
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    name = try container.decodeIfPresent(String.self, forKey: .name)
    lastName = try Self.decodeClearable(forKey: .lastName, in: container)
    birthday = try container.decodeIfPresent(PartialDate.self, forKey: .birthday)
    avatarImageID = try Self.decodeClearable(forKey: .avatarImageID, in: container)
    goodToKnow = try Self.decodeClearable(forKey: .goodToKnow, in: container)
    timezone = try container.decodeIfPresent(String.self, forKey: .timezone)
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(name, forKey: .name)
    if let lastName { try container.encode(lastName, forKey: .lastName) }
    if let birthday {
      var date = container.nestedContainer(keyedBy: BirthdayKeys.self, forKey: .birthday)
      try date.encode(birthday.month, forKey: .month)
      try date.encode(birthday.day, forKey: .day)
      try date.encode(birthday.year, forKey: .year)
    }
    if let avatarImageID { try container.encode(avatarImageID, forKey: .avatarImageID) }
    if let goodToKnow { try container.encode(goodToKnow, forKey: .goodToKnow) }
    try container.encodeIfPresent(timezone, forKey: .timezone)
  }

  /// A field that can be cleared: absent is nil, `null` is `.some(nil)`.
  private static func decodeClearable(
    forKey key: CodingKeys, in container: KeyedDecodingContainer<CodingKeys>
  ) throws -> String?? {
    guard container.contains(key) else { return nil }
    if try container.decodeNil(forKey: key) { return .some(nil) }
    return .some(try container.decode(String.self, forKey: key))
  }
}

/// The body of `POST /users`: a new user. Only the admin makes users. It never has a time zone: the user's own device
/// reports it. See "New user" in `docs/spec.md`.
public struct NewUser: Encodable, Sendable, Equatable {
  /// The first name, 1 to 100 characters.
  public let name: String

  /// The last name, at most 100 characters. Nil is none, and is not sent.
  public let lastName: String?

  /// The month and day, and the year or none. A birthday with no year sends the year as `null`.
  public let birthday: PartialDate

  /// The IDs of the new user's parents. Empty is none, and is not sent.
  public let parentIDs: [String]

  public init(name: String, lastName: String? = nil, birthday: PartialDate, parentIDs: [String] = []) {
    self.name = name
    self.lastName = lastName
    self.birthday = birthday
    self.parentIDs = parentIDs
  }

  enum CodingKeys: String, CodingKey, CaseIterable {
    case name
    case lastName = "last_name"
    case birthday
    case parentIDs = "parent_ids"
  }

  private enum BirthdayKeys: String, CodingKey {
    case month
    case day
    case year
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(name, forKey: .name)
    try container.encodeIfPresent(lastName, forKey: .lastName)
    var date = container.nestedContainer(keyedBy: BirthdayKeys.self, forKey: .birthday)
    try date.encode(birthday.month, forKey: .month)
    try date.encode(birthday.day, forKey: .day)
    try date.encode(birthday.year, forKey: .year)
    if !parentIDs.isEmpty { try container.encode(parentIDs, forKey: .parentIDs) }
  }
}

/// The body of `POST /groups/{id}/users`: the user to add directly to the group.
struct AddGroupUserBody: Encodable, Sendable {
  let userID: String

  enum CodingKeys: String, CodingKey, CaseIterable {
    case userID = "user_id"
  }
}

extension Endpoint where Response == User {
  /// The session's own user.
  static var me: Endpoint {
    Endpoint(route: .me)
  }

  static func user(_ id: String) -> Endpoint {
    Endpoint(route: .user, parameters: ["id": id])
  }

  /// Only the session's own user, `me`, is ever patched with a zone. The app never reports a child's.
  static func reportTimeZone(_ identifier: String) -> Endpoint {
    Endpoint(route: .updateMe, body: UserChanges(timezone: identifier), idempotencyKey: UUID().uuidString)
  }

  /// A merge patch of the session's own user.
  static func updateMe(_ changes: UserChanges) -> Endpoint {
    Endpoint(route: .updateMe, body: changes)
  }

  /// A merge patch of a user's profile, with the unsent change's own key, so that a resend of the change is the same
  /// write. It sends no `If-Match`.
  static func updateUser(_ id: String, _ changes: UserChanges, key: String) -> Endpoint {
    Endpoint(route: .updateUser, parameters: ["id": id], body: changes, idempotencyKey: key)
  }

  /// Confirms the profile of the session's own user. Only the user can.
  static var confirmProfile: Endpoint {
    Endpoint(route: .confirmProfile)
  }

  /// Makes a user, with the form's own key, so that a second Save after a lost answer makes one user.
  static func createUser(_ user: NewUser, key: String) -> Endpoint {
    Endpoint(route: .createUser, body: user, idempotencyKey: key)
  }

  /// Adds the user directly to the group, with a key of its own, for the client's one resend after a lost connection.
  static func addGroupUser(_ userID: String, toGroup groupID: String) -> Endpoint {
    Endpoint(
      route: .addGroupUser, parameters: ["id": groupID], body: AddGroupUserBody(userID: userID),
      idempotencyKey: UUID().uuidString)
  }
}

extension Endpoint where Response == ImageSummary {
  /// Uploads the bytes of an image file, with a key, so that a resend uploads it once. The server reads the file,
  /// whatever its type.
  static func uploadImage(_ file: Data, key: String) -> Endpoint {
    Endpoint(route: .uploadImage, file: file, idempotencyKey: key)
  }
}

extension Endpoint where Response == VersionsBody {
  static func versions(ifNoneMatch etag: String?) -> Endpoint {
    Endpoint(route: .versions, ifNoneMatch: etag)
  }
}

extension Endpoint where Response == Group {
  static func group(_ id: String) -> Endpoint {
    Endpoint(route: .group, parameters: ["id": id])
  }

  /// Makes a group, with the form's own key, so that a second Save after a lost answer makes one group.
  static func createGroup(named name: String, key: String) -> Endpoint {
    Endpoint(route: .createGroup, body: GroupName(name: name), idempotencyKey: key)
  }

  /// Renames the group: a merge patch of its name. It sends no `If-Match` (see "No If-Match" in `docs/spec.md`).
  static func renameGroup(_ id: String, to name: String) -> Endpoint {
    Endpoint(route: .updateGroup, parameters: ["id": id], body: GroupName(name: name))
  }

  /// Puts the inner group directly inside the outer one, with a key of its own, for the client's one resend after
  /// a lost connection. The answer is the inner group.
  static func addGroupGroup(_ innerID: String, toGroup outerID: String) -> Endpoint {
    Endpoint(
      route: .addGroupGroup, parameters: ["id": outerID], body: AddGroupGroupBody(groupID: innerID),
      idempotencyKey: UUID().uuidString)
  }
}

/// The body of `POST /groups`, and of `PATCH /groups/{id}`: the group's name, 1 to 100 characters.
struct GroupName: Encodable, Sendable, Equatable {
  let name: String

  enum CodingKeys: String, CodingKey, CaseIterable {
    case name
  }
}

/// The body of `POST /groups/{id}/groups`: the group to put directly inside the outer one.
struct AddGroupGroupBody: Encodable, Sendable {
  let groupID: String

  enum CodingKeys: String, CodingKey, CaseIterable {
    case groupID = "group_id"
  }
}

extension Endpoint where Response == Occasion {
  static func occasion(_ id: String) -> Endpoint {
    Endpoint(route: .occasion, parameters: ["id": id])
  }
}

extension Endpoint where Response == ListResource {
  static func list(_ id: String) -> Endpoint {
    Endpoint(route: .list, parameters: ["id": id])
  }

  /// A merge patch of the list's name or description, with the unsent change's own key, so that a resend of the
  /// change is the same write. It sends no `If-Match`.
  static func updateList(_ id: String, _ changes: ListChanges, key: String) -> Endpoint {
    Endpoint(route: .updateList, parameters: ["id": id], body: changes, idempotencyKey: key)
  }

  /// Accepts the invitation, with the unsent change's own key. The answer is the list.
  static func acceptInvitation(_ id: String, key: String) -> Endpoint {
    Endpoint(route: .acceptInvitation, parameters: ["id": id], idempotencyKey: key)
  }

  /// Makes an extra list, with the unsent change's own key, so that a resend of the create makes one list. The
  /// answer is the list.
  static func createList(_ list: NewList, key: String) -> Endpoint {
    Endpoint(route: .createList, body: list, idempotencyKey: key)
  }
}

extension Endpoint where Response == Invitation {
  /// Invites the user to the extra list, with the unsent change's own key, so that a resend of the invite makes one
  /// invitation. The answer is the invitation.
  static func createInvitation(toList listID: String, userID: String, key: String) -> Endpoint {
    Endpoint(
      route: .createInvitation, parameters: ["id": listID], body: NewInvitation(userID: userID), idempotencyKey: key)
  }
}

/// The body of `POST /lists/{id}/invitations`: the user to invite.
struct NewInvitation: Encodable, Sendable, Equatable {
  let userID: String

  enum CodingKeys: String, CodingKey, CaseIterable {
    case userID = "user_id"
  }
}

/// The body of `POST /lists`: a new extra list, for the caller or for one of their children. See "A new list for a
/// child" in `docs/spec.md`.
public struct NewList: Encodable, Sendable, Equatable {
  /// The list's name, 1 to 100 characters.
  public let name: String

  /// Markdown about the list, at most 2000 characters. Nil is none, and is not sent.
  public let description: String?

  /// The child that the list is for, who is its recipient. Nil is the caller, the server's default, and is not sent.
  public let recipientID: String?

  public init(name: String, description: String? = nil, recipientID: String? = nil) {
    self.name = name
    self.description = description
    self.recipientID = recipientID
  }

  enum CodingKeys: String, CodingKey, CaseIterable {
    case name
    case description
    case recipientID = "recipient_id"
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(name, forKey: .name)
    try container.encodeIfPresent(description, forKey: .description)
    try container.encodeIfPresent(recipientID, forKey: .recipientID)
  }
}

/// A merge patch of a list: only the fields that change. See `PATCH /lists/{id}` in the server's route table.
public struct ListChanges: Codable, Sendable, Equatable {
  /// The list's name, 1 to 100 characters. It can't be cleared.
  public var name: String?

  /// Markdown about the list, at most 2000 characters. An empty string clears it.
  public var description: String?

  public init(name: String? = nil, description: String? = nil) {
    self.name = name
    self.description = description
  }

  /// Whether the patch changes nothing.
  public var isEmpty: Bool { name == nil && description == nil }

  enum CodingKeys: String, CodingKey, CaseIterable {
    case name
    case description
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(name, forKey: .name)
    try container.encodeIfPresent(description, forKey: .description)
  }
}

extension Endpoint where Response == Item {
  static func item(_ id: String) -> Endpoint {
    Endpoint(route: .item, parameters: ["id": id])
  }

  /// A merge patch of the item, with the unsent change's own key, so that a resend of the change is the same write.
  /// It sends no `If-Match`.
  static func updateItem(_ id: String, _ changes: ItemChanges, key: String) -> Endpoint {
    Endpoint(route: .updateItem, parameters: ["id": id], body: changes, idempotencyKey: key)
  }

  /// Reads each store link of the item again, with a key of its own, so that a resend after a lost connection reads
  /// nothing again.
  static func refreshPrices(_ id: String) -> Endpoint {
    Endpoint(route: .refreshPrices, parameters: ["id": id], idempotencyKey: UUID().uuidString)
  }
}

/// The body of `POST /items/{id}/store-links`: the address that the user pasted. The server reads it.
struct AddStoreLinkBody: Encodable, Sendable {
  let url: String

  enum CodingKeys: String, CodingKey, CaseIterable {
    case url
  }
}

extension Endpoint where Response == StoreLink {
  /// Adds a store link to the item, with the key that Add link keeps, so that a resend after a lost connection, or a
  /// second tap after a lost answer, adds it once and reads the page once.
  static func addStoreLink(_ url: String, toItem itemID: String, key: String) -> Endpoint {
    Endpoint(
      route: .addStoreLink, parameters: ["id": itemID], body: AddStoreLinkBody(url: url), idempotencyKey: key)
  }

  /// A merge patch of the store link's price, with the unsent change's own key, so that a resend of the change is the
  /// same write. It sends no `If-Match`.
  static func updateStoreLink(_ id: String, ofItem itemID: String, _ changes: StoreLinkChanges, key: String)
    -> Endpoint
  {
    Endpoint(
      route: .updateStoreLink, parameters: ["id": itemID, "store_link_id": id], body: changes, idempotencyKey: key)
  }
}

extension Endpoint where Response == Invitation {
  static func invitation(_ id: String) -> Endpoint {
    Endpoint(route: .invitation, parameters: ["id": id])
  }
}

extension Endpoint where Response == Gift {
  static func gift(_ id: String) -> Endpoint {
    Endpoint(route: .gift, parameters: ["id": id])
  }
}

/// The body of `POST /gifts/{id}/acknowledge`: the codes of the flags to clear. The app always names them, so an
/// answer clears only its own flag.
struct AcknowledgeBody: Encodable, Sendable {
  let codes: [String]

  enum CodingKeys: String, CodingKey, CaseIterable {
    case codes
  }
}

/// The body of `POST /items/{id}/gifts`: one, for the occasion named, or for the server's own pick when none is. See
/// "Claims are online only" in `docs/spec.md`.
struct ClaimBody: Encodable, Sendable {
  let quantity: Int

  /// One of the occasions that the giver may pick. Nil leaves the pick to the server: the soonest of them.
  let occasionID: String?

  enum CodingKeys: String, CodingKey, CaseIterable {
    case quantity
    case occasionID = "occasion_id"
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(quantity, forKey: .quantity)
    try container.encodeIfPresent(occasionID, forKey: .occasionID)
  }
}

/// The body of `PATCH /gifts/{id}`: a merge patch of only the fields changed, so a field that is absent doesn't
/// change. The giver's unsent changes to an open gift send it, with no `If-Match`. See "No If-Match" in
/// `docs/spec.md`.
public struct GiftChanges: Codable, Sendable, Equatable {
  /// The giver's private mark: bought, or not.
  public var isBought: Bool?

  /// Who the gift is from, at most 60 characters. An empty string clears it.
  public var fromLabel: String?

  /// The giver's private note, at most 2000 characters. An empty string clears it.
  public var note: String?

  /// How many the giver gets, at least 1. A raise is a claim: the server can refuse it with 409
  /// `item_fully_claimed`, and a recipient of the list never raises (403 `quantity_raise_not_allowed`).
  public var quantity: Int?

  /// The occasion: one of `GET /occasions?list_id=` for the gift's list, else 422 `occasion_not_allowed`. A giver who
  /// can see none of the other recipients can't pick one (422 `occasion_locked`). When the giver has another open
  /// gift on the item for that occasion, the two merge, and the answer is the gift that stays.
  public var occasionID: String?

  public init(
    isBought: Bool? = nil, fromLabel: String? = nil, note: String? = nil, quantity: Int? = nil,
    occasionID: String? = nil
  ) {
    self.isBought = isBought
    self.fromLabel = fromLabel
    self.note = note
    self.quantity = quantity
    self.occasionID = occasionID
  }

  enum CodingKeys: String, CodingKey, CaseIterable {
    case isBought = "is_bought"
    case fromLabel = "from_label"
    case note
    case quantity
    case occasionID = "occasion_id"
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encodeIfPresent(isBought, forKey: .isBought)
    try container.encodeIfPresent(fromLabel, forKey: .fromLabel)
    try container.encodeIfPresent(note, forKey: .note)
    try container.encodeIfPresent(quantity, forKey: .quantity)
    try container.encodeIfPresent(occasionID, forKey: .occasionID)
  }
}

extension Endpoint where Response == Gift {
  /// A merge patch of the giver's open gift, with the unsent change's own key, so that a resend of the change is the
  /// same write. It sends no `If-Match`.
  static func updateGift(_ id: String, _ changes: GiftChanges, key: String) -> Endpoint {
    Endpoint(route: .updateGift, parameters: ["id": id], body: changes, idempotencyKey: key)
  }

  /// Answers the flags with the codes on the giver's open gift, with the unsent change's own key. Keep it is the
  /// answer `removed`.
  static func acknowledgeGift(_ id: String, codes: [String], key: String) -> Endpoint {
    Endpoint(
      route: .acknowledgeGift, parameters: ["id": id], body: AcknowledgeBody(codes: codes), idempotencyKey: key)
  }

  /// Claims one of the item, for the occasion, or for the soonest occasion that the giver may pick when none is
  /// named, with a key of its own, so that a resend after a lost connection makes one gift.
  static func claim(_ itemID: String, occasionID: String? = nil) -> Endpoint {
    Endpoint(
      route: .claim, parameters: ["id": itemID], body: ClaimBody(quantity: 1, occasionID: occasionID),
      idempotencyKey: UUID().uuidString)
  }
}

extension Endpoint where Response == NoContent {
  /// Deletes the group. The users in it, and the groups inside it, stay. It sends no `If-Match`.
  static func deleteGroup(_ id: String) -> Endpoint {
    Endpoint(route: .deleteGroup, parameters: ["id": id])
  }

  /// Takes the user out of the group that they are directly in.
  static func removeGroupUser(_ userID: String, fromGroup groupID: String) -> Endpoint {
    Endpoint(route: .removeGroupUser, parameters: ["id": groupID, "user_id": userID])
  }

  /// Takes the inner group out of the outer one, which it is directly inside.
  static func removeGroupGroup(_ innerID: String, fromGroup outerID: String) -> Endpoint {
    Endpoint(route: .removeGroupGroup, parameters: ["id": outerID, "group_id": innerID])
  }

  /// Signs out: the server revokes the session that the token is of.
  static var revokeCurrentSession: Endpoint {
    Endpoint(route: .revokeCurrentSession)
  }

  /// Takes a store off the blocked list. Only the admin can. It sends no `If-Match` (see "No If-Match" in
  /// `docs/spec.md`).
  static func unblockStore(_ id: String) -> Endpoint {
    Endpoint(route: .unblockStore, parameters: ["id": id])
  }

  /// The giver unclaims their open gift, with the unsent change's own key. It sends no `If-Match` (see "No
  /// If-Match" in `docs/spec.md`).
  static func unclaimGift(_ id: String, key: String) -> Endpoint {
    Endpoint(route: .unclaimGift, parameters: ["id": id], idempotencyKey: key)
  }

  /// A recipient of a given gift, or their parent, says that it didn't arrive, with a key of its own, so that a
  /// resend after a lost connection gets the first answer again.
  static func restoreGift(_ id: String) -> Endpoint {
    Endpoint(route: .restoreGift, parameters: ["id": id], idempotencyKey: UUID().uuidString)
  }

  /// The recipient leaves the extra list, or their parent makes them leave. It sends no `If-Match` (see "No
  /// If-Match" in `docs/spec.md`).
  static func leaveList(_ listID: String, userID: String) -> Endpoint {
    Endpoint(route: .leaveList, parameters: ["id": listID, "user_id": userID])
  }

  /// Deletes the extra list and its items, with the unsent change's own key. It sends no `If-Match`.
  static func deleteList(_ id: String, key: String) -> Endpoint {
    Endpoint(route: .deleteList, parameters: ["id": id], idempotencyKey: key)
  }

  /// Declines the invitation, with the unsent change's own key. It sends no `If-Match`.
  static func declineInvitation(_ id: String, key: String) -> Endpoint {
    Endpoint(route: .declineInvitation, parameters: ["id": id], idempotencyKey: key)
  }

  /// Deletes the item, with the unsent change's own key. It sends no `If-Match`.
  static func deleteItem(_ id: String, key: String) -> Endpoint {
    Endpoint(route: .deleteItem, parameters: ["id": id], idempotencyKey: key)
  }

  /// Deletes the store link, with the unsent change's own key. It sends no `If-Match`.
  static func deleteStoreLink(_ id: String, ofItem itemID: String, key: String) -> Endpoint {
    Endpoint(route: .deleteStoreLink, parameters: ["id": itemID, "store_link_id": id], idempotencyKey: key)
  }
}

/// The body of `POST /blocked-stores`: a host name, or a web address of the store. The server names the store by
/// its host.
struct BlockStoreBody: Encodable, Sendable {
  let store: String

  enum CodingKeys: String, CodingKey, CaseIterable {
    case store
  }
}

extension Endpoint where Response == BlockedStore {
  /// Blocks a store, with a key of its own, so that a resend after a lost connection blocks it once.
  static func blockStore(_ store: String) -> Endpoint {
    Endpoint(route: .blockStore, body: BlockStoreBody(store: store), idempotencyKey: UUID().uuidString)
  }
}

extension Endpoint {
  /// One page of a collection: the largest page that the server gives, from the cursor of the page before it.
  /// `filters` are the route's own query parameters, such as `group_id`.
  static func page<Row>(
    of route: Route,
    id: String? = nil,
    filters: [String: String] = [:],
    cursor: String?
  ) -> Endpoint where Response == Page<Row> {
    var query = filters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    query.append(URLQueryItem(name: "limit", value: String(APIClient.pageSize)))
    if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
    return Endpoint(route: route, parameters: id.map { ["id": $0] } ?? [:], query: query)
  }
}
