import WebKit
import XCTest

final class XPostTests: XCTestCase {
    private func post(_ link: String) throws -> XPost {
        try XCTUnwrap(URL(string: link).flatMap { XPost($0) })
    }

    func testPostLinkOrTextFromX() throws {
        for link in ["https://x.com/abc/status/1876543210987654321?s=46&t=shared",
                     "https://mobile.twitter.com/abc/status/1876543210987654321/video/1",
                     "https://twitter.com/i/web/status/1876543210987654321",
                     "https://x.com/i/status/1876543210987654321"] {
            XCTAssertEqual(try post(link).id, "1876543210987654321")
        }
        let link = try XCTUnwrap(XPost.link(in: "🏔️ 写真と動画\nhttps://x.com/abc/status/123?s=20"))
        XCTAssertEqual(XPost(link)?.id, "123")
        for link in ["https://x.com.example.org/abc/status/123", "https://x.com/abc/status/123abc",
                     "https://x.com/abc/status/123/video/0", "https://x.com/abc", "https://a@x.com/abc/status/1"] {
            XCTAssertNil(XPost(try XCTUnwrap(URL(string: link))), link)
        }
        XCTAssertNil(XPost.link(in: "https://example.org/post"))
    }

    func testShareSheetPostTextAndBytes() async throws {
        let caption = "Video https://x.com/i/status/123?s=46"
        let bytes = NSItemProvider()
        bytes.registerDataRepresentation(forTypeIdentifier: "public.utf8-plain-text", visibility: .all) { complete in
            complete(Data(caption.utf8), nil)
            return nil
        }
        for provider in [NSItemProvider(object: caption as NSString), bytes] {
            let address = await XPost.sharedLink(from: provider)
            XCTAssertEqual(address.flatMap { XPost($0) }?.id, "123")
        }
    }

    @MainActor
    func testWidgetMediaWithoutResourceTimingsOrSecondRequest() async throws {
        let view = WKWebView()
        let script = """
        const location = new URL('https://platform.twitter.com/embed/Tweet.html?id=123');
        class XMLHttpRequest extends EventTarget {
            send() {
                this.status = 200;
                this.responseURL = 'https://cdn.syndication.twimg.com/tweet-result?id=123';
                this.responseText = JSON.stringify({id_str:'123',mediaDetails:[{type:'video',video_info:{
                    variants:[{content_type:'video/mp4',url:'https://video.twimg.com/sample.mp4'}]
                }}]});
                this.dispatchEvent(new Event('load'));
            }
        }
        """ + "\n" + XPost.observeMedia + "\nnew XMLHttpRequest().send();\n" + XPost.readMedia
        let result = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        let data = Data(try XCTUnwrap(result as? String).utf8)
        XCTAssertEqual(try post("https://x.com/i/status/123").candidates(in: data).first?.lastPathComponent, "sample.mp4")
    }

    func testPostVideoQualitiesAndSpecificMedia() throws {
        let data = Data("""
        {"id_str":"123","mediaDetails":[
          {"type":"photo","media_url_https":"https://pbs.twimg.com/media/a.jpg"},
          {"type":"video","media_url_https":"https://pbs.twimg.com/cover.jpg","video_info":{"variants":[
            {"content_type":"application/x-mpegURL","url":"https://video.twimg.com/v.m3u8"},
            {"content_type":"video/mp4","bitrate":64000,"url":"https://video.twimg.com/s.mp4"},
            {"content_type":"video/mp4","bitrate":950000,"url":"https://video.twimg.com/l.mp4?tag=12"},
            {"content_type":"video/mp4","bitrate":950000,"url":"https://video.twimg.com/l.mp4?tag=12"}
          ]}},
          {"type":"animated_gif","media_url_https":"https://pbs.twimg.com/poster.png","video_info":{"variants":[
            {"content_type":"video/mp4","bitrate":0,"url":"https://video.twimg.com/tweet_video/g.mp4"}
          ]}}
        ]}
        """.utf8)
        let url = "https://x.com/abc/status/123"
        let mp4 = ["https://video.twimg.com/l.mp4?tag=12", "https://video.twimg.com/s.mp4"]
        XCTAssertEqual(try post(url).candidates(in: data).map(\.absoluteString), mp4)
        XCTAssertEqual(try post(url + "/video/2").candidates(in: data).map(\.absoluteString), mp4)
        XCTAssertEqual(try post(url + "/photo/1").candidates(in: data).first?.lastPathComponent, "a.jpg")
        XCTAssertEqual(try post(url + "/video/3").candidates(in: data).first?.lastPathComponent, "g.mp4")
        XCTAssertTrue(try post(url + "/video/4").candidates(in: data).isEmpty)
        XCTAssertTrue(try post(url + "4").candidates(in: data).isEmpty)
    }

    func testUnavailableVideoDoesNotReturnItsPosterOrOtherHosts() throws {
        let item = try post("https://x.com/abc/status/123")
        let data = Data("""
        {"id_str":"123","mediaDetails":[
          {"type":"video","media_url_https":"https://pbs.twimg.com/poster.jpg","video_info":{"variants":[
            {"content_type":"video/mp4","url":"http://video.twimg.com/a.mp4"},
            {"content_type":"video/mp4","url":"https://video.twimg.com.example.org/a.mp4"},
            {"content_type":"video/mp4","url":"file:///a.mp4"},
            {"content_type":"application/x-mpegURL","url":"https://video.twimg.com/a.m3u8"}
          ]}}
        ]}
        """.utf8)
        XCTAssertTrue(item.candidates(in: data).isEmpty)
        XCTAssertTrue(item.candidates(in: Data("{}".utf8)).isEmpty)
    }

    /// Exercise the widget reader in WebKit without a live post or a network connection.
    @MainActor
    func testReadingAnEmbeddedGIFInWebKit() async throws {
        let view = WKWebView()
        let script = """
        const performance = {getEntriesByType: () => [
            {name: 'https://example.org/unrelated'},
            {name: 'https://cdn.syndication.twimg.com/tweet-result?id=123'}
        ]};
        const fetch = async (address, options) => {
            if (!address.endsWith('id=123') || options.credentials !== 'omit') throw Error();
            return {ok: true, json: async () => ({
                id_str: '123', mediaDetails: [{type: 'animated_gif', video_info: {
                    variants: [{content_type: 'video/mp4', url: 'https://video.twimg.com/tweet_video/a.mp4'}]
                }}]
            })};
        };
        """ + "\n" + XPost.readMedia
        let result = try await view.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
        let data = Data(try XCTUnwrap(result as? String).utf8)
        let item = try post("https://twitter.com/abc/status/123")
        XCTAssertEqual(item.candidates(in: data).map(\.lastPathComponent), ["a.mp4"])
    }
}
