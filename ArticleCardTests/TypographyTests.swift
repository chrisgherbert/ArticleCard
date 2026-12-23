import AppKit
import Testing
@testable import ArticleCardCore

@MainActor
struct TypographyTests {
    @Test func readsEpisodeHeadingAndShortSubtitle() async throws {
        let html = """
        <article style="font: 400 16px Georgia">
          <h2>Unrelated section</h2>
          <div class="dt-post-show-heading">
            <h2 class="dt-post-show-title" style="font: 700 34px Charter">Episode title</h2>
            <p class="dt-post-show-subtitle" style="font: italic 400 20px Helvetica">A short subtitle.</p>
          </div>
        </article>
        """
        let fetcher = PageFetcher()
        let page = try await fetcher.snapshot(html: html, baseURL: URL(string: "https://example.com/p/show")!)
        let fonts = MetadataExtractor.extract(page).fonts
        #expect(page.h1 == "Episode title")
        #expect(page.deck == "A short subtitle.")
        #expect(fonts.headlineFromBody == false && fonts.subheadFromBody == false)
        #expect(fonts.headlineFamilies.first == "Charter" && fonts.headlineWeight == 700)
        #expect(fonts.bodyFamilies.first == "Helvetica" && fonts.bodyItalic == true)
    }
}
