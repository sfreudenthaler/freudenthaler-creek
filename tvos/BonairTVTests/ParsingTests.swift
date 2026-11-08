import Foundation
import Testing
@testable import BonairTV

// Port of app/src/test/.../ParsingTest.kt, case for case.

private let now: Int64 = 1_730_980_800_000 // 2024-11-07T12:00:00Z

private func d(_ s: String) -> Data { Data(s.utf8) }

private func loginFails(_ body: String) -> String {
    do {
        _ = try parseAccountInfo(d(body), nowMs: now)
        return "no error"
    } catch let e as XtreamError {
        return e.message
    } catch {
        return "\(error)"
    }
}

// MARK: account

@Test func accountValid() throws {
    let info = try parseAccountInfo(d("""
        {"user_info":{"auth":1,"status":"Active","exp_date":"1767225600","max_connections":4,"active_cons":1,
         "allowed_output_formats":["m3u8","ts"]},"server_info":{"url":"x"}}
        """), nowMs: now)
    #expect(info.status == "Active")
    #expect(info.expiresAt == 1_767_225_600_000)
    #expect(info.maxConnections == 4)
    #expect(info.activeConnections == 1)
    #expect(info.formats == ["m3u8", "ts"])
}

@Test func accountStringTypedNumbersAndNoExpiry() throws {
    let info = try parseAccountInfo(d(#"{"user_info":{"auth":"1","status":"active","exp_date":null,"max_connections":"2","active_cons":"0"}}"#), nowMs: now)
    #expect(info.expiresAt == nil)
    #expect(info.maxConnections == 2)
    #expect(info.activeConnections == 0)
    #expect(info.formats == [])
    for exp in [#""""#, #""null""#] {
        #expect(try parseAccountInfo(d(#"{"user_info":{"auth":1,"status":"Active","exp_date":\#(exp)}}"#), nowMs: now).expiresAt == nil)
    }
}

@Test func accountDefaults() throws {
    let info = try parseAccountInfo(d(#"{"user_info":{"auth":1,"status":"Active","max_connections":""}}"#), nowMs: now)
    #expect(info.maxConnections == 1)
    #expect(info.activeConnections == 0)
}

@Test func accountRejected() {
    let invalid = "Invalid username or password"
    #expect(loginFails(#"{"user_info":{"auth":0}}"#) == invalid)
    #expect(loginFails("[]") == invalid)
    #expect(loginFails("") == invalid)
    #expect(loginFails("<html><body>Forbidden</body></html>") == invalid)
    #expect(loginFails(#"{"server_info":{}}"#) == invalid)
    #expect(loginFails(#"{"user_info":{"auth":1,"status":"Active","exp_date":1700000000}}"#) == "Account expired")
    #expect(loginFails(#"{"user_info":{"auth":1,"status":"Banned"}}"#) == "Account Banned")
}

// MARK: channels / categories

@Test func channelsLenient() {
    let chans = parseChannels(d("""
        [
          {"num":1,"name":"BBC One","stream_id":12345,"stream_icon":"http://x/a.png","epg_channel_id":"bbc1.uk","category_id":"12"},
          {"num":"2","name":"Two","stream_id":"67","stream_icon":"","epg_channel_id":"","category_id":7},
          {"name":"No id","epg_channel_id":"x"},
          {"name":"Null cat","stream_id":8,"epg_channel_id":null,"category_id":null}
        ]
        """))
    #expect(chans.map(\.id) == [12345, 67, 8])
    #expect(chans[0] == Channel(id: 12345, name: "BBC One", num: 1, icon: "http://x/a.png", epgId: "bbc1.uk", categoryId: "12"))
    #expect(chans[1] == Channel(id: 67, name: "Two", num: 2, icon: nil, epgId: nil, categoryId: "7"))
    #expect(chans[2] == Channel(id: 8, name: "Null cat", num: 0, icon: nil, epgId: nil, categoryId: nil))
    #expect(parseChannels(d("false")) == [])
}

@Test func categories() {
    #expect(parseCategories(d(#"[{"category_id":"12","category_name":"UK | Sports","parent_id":0},{"category_id":3,"category_name":"News"}]"#))
        == [Category(id: "12", name: "UK | Sports"), Category(id: "3", name: "News")])
    #expect(parseCategories(d("{}")) == [])
}

// MARK: urls

@Test func normalize() {
    #expect(normalizeServer("  host.tv/ ") == "https://host.tv")
    #expect(normalizeServer("http://host.tv:8080/player_api.php?username=a") == "http://host.tv:8080")
    #expect(normalizeServer("https://host.tv/sub/") == "https://host.tv/sub")
    #expect(normalizeServer("https://host.tv") == "https://host.tv")
}

@Test func urlsEncodeCredentials() {
    let x = Xtream(account: Account(server: "https://host.tv", username: "u ser", password: "p@ss/w+rd"), session: .shared)
    let ch = Channel(id: 42, name: "", num: 0, icon: nil, epgId: nil, categoryId: nil)
    #expect(x.streamURL(ch).absoluteString == "https://host.tv/live/u%20ser/p@ss%2Fw+rd/42.m3u8")
    #expect(x.xmltvURL().absoluteString == "https://host.tv/xmltv.php?username=u%20ser&password=p%40ss%2Fw%2Brd")
}
