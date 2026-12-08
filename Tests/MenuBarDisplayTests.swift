import XCTest
@testable import SplashMenuBar

/// The menu bar's display setting: how each server state formats under
/// each mode, and the model-id shortening the model display uses.
final class MenuBarDisplayTests: XCTestCase {
    func testSpeedModeKeepsTheExistingTitles() {
        let starting = MenuBarStatus.render(.starting(0.42), mode: .speed,
                                            model: nil, lastTokens: nil)
        XCTAssertEqual(starting.title, " ● 42%")
        XCTAssertTrue(starting.startingUp)
        let loading = MenuBarStatus.render(.starting(nil), mode: .speed,
                                           model: nil, lastTokens: nil)
        XCTAssertEqual(loading.title, " ●")
        XCTAssertTrue(loading.startingUp)
        XCTAssertEqual(MenuBarStatus.render(.prefill(0.63), mode: .speed,
                                            model: nil, lastTokens: nil).title, " ◐ 63%")
        XCTAssertEqual(MenuBarStatus.render(.decoding(78.5), mode: .speed,
                                            model: "o/r:V", lastTokens: 10).title, " 78.5 t/s")
        XCTAssertEqual(MenuBarStatus.render(.serving, mode: .speed,
                                            model: "o/r:V", lastTokens: 10).title, " ●")
        XCTAssertEqual(MenuBarStatus.render(.crashed, mode: .speed,
                                            model: nil, lastTokens: nil).title, " ✕")
        XCTAssertEqual(MenuBarStatus.render(.none, mode: .speed,
                                            model: nil, lastTokens: nil).title, "")
    }

    func testModelModeSwapsTheSteadyMetric() {
        let id = "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M"
        XCTAssertEqual(MenuBarStatus.render(.serving, mode: .model, model: id,
                                            lastTokens: nil).title, " ● Qwen3.8-27B")
        XCTAssertEqual(MenuBarStatus.render(.decoding(78.5), mode: .model, model: id,
                                            lastTokens: nil).title, " ● Qwen3.8-27B")
        // No model known yet: the dot alone, as in speed mode.
        XCTAssertEqual(MenuBarStatus.render(.serving, mode: .model, model: nil,
                                            lastTokens: nil).title, " ●")
        // The transient states read the same as in speed mode.
        XCTAssertEqual(MenuBarStatus.render(.prefill(0.63), mode: .model, model: id,
                                            lastTokens: nil).title, " ◐ 63%")
        XCTAssertEqual(MenuBarStatus.render(.crashed, mode: .model, model: id,
                                            lastTokens: nil).title, " ✕")
    }

    func testLastTokensModeSwapsTheSteadyMetric() {
        // Fmt.int groups by the test machine's locale; the test asserts the
        // shape (dot + figure + " tok"), not the separator.
        let tokens = Fmt.int(2341)
        XCTAssertEqual(MenuBarStatus.render(.serving, mode: .lastTokens, model: nil,
                                            lastTokens: 2341).title, " ● \(tokens) tok")
        XCTAssertEqual(MenuBarStatus.render(.decoding(78.5), mode: .lastTokens, model: nil,
                                            lastTokens: 2341).title, " ● \(tokens) tok")
        // No finished request yet: the dot alone.
        XCTAssertEqual(MenuBarStatus.render(.serving, mode: .lastTokens, model: nil,
                                            lastTokens: nil).title, " ●")
    }

    func testIconOnlyHidesEveryText() {
        let contents: [MenuBarContent] = [.starting(0.5), .starting(nil), .prefill(0.1),
                                          .decoding(10), .serving, .crashed, .none]
        for content in contents {
            XCTAssertEqual(MenuBarStatus.render(content, mode: .iconOnly,
                                                model: "o/r", lastTokens: 5).title, "")
        }
    }

    func testShortModelName() {
        XCTAssertEqual(MenuBarStatus.shortModelName("unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M"),
                       "Qwen3.8-27B")
        XCTAssertEqual(
            MenuBarStatus.shortModelName("mlx-community/Llama-3.2-1B-Instruct-4bit"),
            "Llama-3.2-1B-Instruct-4bit")
        XCTAssertEqual(MenuBarStatus.shortModelName("Qwen3-4B-gguf"), "Qwen3-4B")
        XCTAssertEqual(MenuBarStatus.shortModelName("repo-without-org"), "repo-without-org")
        XCTAssertEqual(MenuBarStatus.shortModelName(""), "")
    }
}
