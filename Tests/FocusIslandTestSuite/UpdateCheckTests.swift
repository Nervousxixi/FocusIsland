import Foundation
import TokenisleCore

/// Update check (1.1.1): version comparison, the 24 h throttle, release parsing and the checker
/// itself with a fake network.
extension TokenisleTestRunner {
    static func runUpdateCheckTests(_ harness: TestHarness) {
        func check(_ condition: Bool, _ name: String, file: String = #file, line: Int = #line) {
            harness.check(condition, name, file: file, line: line)
        }
        let page = URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0")!

        // Version comparison
        check(SemanticVersion("1.1.1")! > SemanticVersion("1.1.0")!, "update: patch is compared")
        check(SemanticVersion("1.10.0")! > SemanticVersion("1.9.9")!, "update: numbers compare as numbers, not text")
        check(SemanticVersion("2.0.0")! > SemanticVersion("1.99.99")!, "update: major wins")
        check(SemanticVersion("v1.2.0") == SemanticVersion("1.2.0"), "update: leading v is ignored")
        check(SemanticVersion("1.2") == SemanticVersion("1.2.0"), "update: missing patch counts as 0")
        check(SemanticVersion("1.2.0-beta") == nil, "update: pre-release tag is not a version")
        check(SemanticVersion("latest") == nil && SemanticVersion("") == nil && SemanticVersion("1..2") == nil, "update: junk is rejected")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v1.2.0", url: page)?.version == "1.2.0", "update: newer release is offered")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v1.1.1", url: page) == nil, "update: same version is not offered")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v1.0.0", url: page) == nil, "update: older release is not offered")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v9.0.0", url: URL(string: "https://evil.example/x")!) == nil, "update: only a github.com page is accepted")
        check(UpdateCheckPolicy.newerRelease(current: "1.1.1", latestTag: "v9.0.0", url: URL(string: "http://github.com/x")!) == nil, "update: http page is refused")

        // Throttle
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: nil, lastAttempt: nil, now: t0), "update: first launch checks")
        check(!UpdateCheckPolicy.shouldCheck(lastSuccess: t0, lastAttempt: t0, now: t0.addingTimeInterval(3600 * 23)), "update: not again within 24 h")
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: t0, lastAttempt: t0, now: t0.addingTimeInterval(3600 * 24 + 1)), "update: again after 24 h")
        check(!UpdateCheckPolicy.shouldCheck(lastSuccess: nil, lastAttempt: t0, now: t0.addingTimeInterval(600)), "update: a failed attempt waits an hour")
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: nil, lastAttempt: t0, now: t0.addingTimeInterval(3601)), "update: retry after a failed attempt")
        check(UpdateCheckPolicy.shouldCheck(lastSuccess: t0.addingTimeInterval(1000), lastAttempt: t0.addingTimeInterval(1000), now: t0), "update: a clock set back counts as due")

        // Environment switches
        check(UpdateCheckPolicy.isDisabled(environment: ["TOKENISLE_UPDATE_CHECK": "0"]), "update: env switch turns it off")
        check(!UpdateCheckPolicy.isDisabled(environment: [:]) && !UpdateCheckPolicy.isDisabled(environment: ["TOKENISLE_UPDATE_CHECK": "1"]), "update: on by default")
        check(UpdateCheckPolicy.currentVersion(bundleVersion: "1.1.1", environment: ["TOKENISLE_UPDATE_FAKE_VERSION": "1.0.0"]) == "1.0.0", "update: fake version for demos")
        check(UpdateCheckPolicy.currentVersion(bundleVersion: "1.1.1", environment: ["TOKENISLE_UPDATE_FAKE_VERSION": "junk"]) == "1.1.1", "update: bad fake version ignored")

        // Release JSON
        let good = Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0","draft":false,"prerelease":false}"#.utf8)
        check(UpdateCheckPolicy.parseRelease(good)?.tag == "v1.2.0", "update: release JSON parsed")
        check(UpdateCheckPolicy.parseRelease(Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/x/y","prerelease":true}"#.utf8)) == nil, "update: pre-release ignored")
        check(UpdateCheckPolicy.parseRelease(Data(#"{"message":"rate limit exceeded"}"#.utf8)) == nil, "update: rate-limit answer ignored")
        check(UpdateCheckPolicy.parseRelease(Data("not json".utf8)) == nil, "update: garbage ignored")

        // Setting default
        check(SurfaceSettings().autoCheckForUpdates, "update: automatic check is on by default")
        let oldFile = Data(#"{"showMenuBar":true}"#.utf8)
        check((try? JSONDecoder().decode(SurfaceSettings.self, from: oldFile))?.autoCheckForUpdates == true, "update: settings file from 1.1.0 keeps it on")
        var off = SurfaceSettings(); off.autoCheckForUpdates = false
        let roundTrip = (try? JSONEncoder().encode(off)).flatMap { try? JSONDecoder().decode(SurfaceSettings.self, from: $0) }
        check(roundTrip?.autoCheckForUpdates == false, "update: the switch is saved")

        // The checker with a fake network (the main run loop is spun until the Task is done)
        final class Counter: @unchecked Sendable { var calls = 0; var agents: [String] = [] }
        func suite() -> UserDefaults {
            let name = "TokenisleUpdateTests-\(UUID().uuidString)"
            let d = UserDefaults(suiteName: name)!
            d.removePersistentDomain(forName: name)
            return d
        }
        func run(_ work: @escaping @MainActor () async -> Void) {
            var done = false
            Task { @MainActor in await work(); done = true }
            let limit = Date().addingTimeInterval(10)
            while !done && Date() < limit { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            if !done { harness.check(false, "update: async test finished in time", file: #file, line: #line) }
        }
        let latest = Data(#"{"tag_name":"v1.2.0","html_url":"https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0"}"#.utf8)
        run {
            let counter = Counter()
            var clock = t0
            let d = suite()
            let checker = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.1.1", now: { clock }, fetch: { _, agent in
                counter.calls += 1; counter.agents.append(agent); return latest
            })
            check(checker.available == nil, "update: nothing known at first")
            await checker.checkIfDue(enabled: true)
            check(counter.calls == 1 && checker.available?.version == "1.2.0", "update: launch check finds the newer release")
            check(counter.agents.first == "Tokenisle/1.1.1", "update: only the app version is sent as User-Agent")
            clock = t0.addingTimeInterval(3600 * 5)
            await checker.checkIfDue(enabled: true)
            check(counter.calls == 1, "update: no second request within 24 h")
            let relaunched = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.1.1", now: { clock }, fetch: { _, _ in counter.calls += 1; return latest })
            check(relaunched.available?.version == "1.2.0", "update: the known update is remembered across launches")
            clock = t0.addingTimeInterval(3600 * 25)
            await checker.checkIfDue(enabled: true)
            check(counter.calls == 2, "update: checks again after 24 h")
            let manual = await checker.checkNow()
            check(manual == .updateAvailable(UpdateInfo(version: "1.2.0", url: URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0")!)) && counter.calls == 3, "update: manual check ignores the throttle")
        }
        run {
            let counter = Counter()
            let d = suite()
            let off = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in counter.calls += 1; return latest })
            await off.checkIfDue(enabled: false)
            check(counter.calls == 0, "update: switched off in settings, no request")
            let env = UpdateChecker(defaults: d, environment: ["TOKENISLE_UPDATE_CHECK": "0"], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in counter.calls += 1; return latest })
            await env.checkIfDue(enabled: true)
            check(counter.calls == 0, "update: switched off by environment, no request")
        }
        run {
            let d = suite()
            let same = UpdateChecker(defaults: d, environment: [:], bundleVersion: "1.2.0", now: { t0 }, fetch: { _, _ in latest })
            let r = await same.checkNow()
            check(r == .upToDate && same.available == nil, "update: manual check reports up to date")
            struct Offline: Error {}
            let down = UpdateChecker(defaults: suite(), environment: [:], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in throw Offline() })
            await down.checkIfDue(enabled: true)
            check(down.available == nil, "update: network error is silent")
            check(await down.checkNow() == .failed, "update: manual check reports failure")
            let limited = UpdateChecker(defaults: suite(), environment: [:], bundleVersion: "1.1.1", now: { t0 }, fetch: { _, _ in Data(#"{"message":"API rate limit exceeded"}"#.utf8) })
            check(await limited.checkNow() == .failed && limited.available == nil, "update: rate limit is silent")
            let fake = UpdateChecker(defaults: suite(), environment: ["TOKENISLE_UPDATE_FAKE_VERSION": "1.0.0"], bundleVersion: "1.2.0", now: { t0 }, fetch: { _, _ in latest })
            check(await fake.checkNow() == .updateAvailable(UpdateInfo(version: "1.2.0", url: URL(string: "https://github.com/Nervousxixi/Tokenisle/releases/tag/v1.2.0")!)), "update: fake version shows the update state")
        }
    }
}
