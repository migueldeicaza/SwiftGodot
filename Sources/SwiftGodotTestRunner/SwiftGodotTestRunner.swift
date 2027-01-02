//
//  main.swift
//  SwiftGodotTestRunner
//
//  CLI tool that builds the test extension, launches Godot, and reports results
//

import Foundation

#if SWIFTGODOT_VENDORED_MODULE_NAMES
let swiftGodotProductName = "XogotSwiftGodot"
let swiftGodotRuntimeProductName = "XogotSwiftGodotRuntime"
#else
let swiftGodotProductName = "SwiftGodot"
let swiftGodotRuntimeProductName = "SwiftGodotRuntime"
#endif

@main
struct SwiftGodotTestRunner {
    /// Locates an executable by name on PATH, returning its full path, or `nil` if not found.
    /// Uses `where.exe` on Windows and `/usr/bin/which` elsewhere.
    static func findExecutable(_ name: String) -> String? {
        let process = Process()
        #if os(Windows)
        let systemRoot = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        process.executableURL = URL(fileURLWithPath: "\(systemRoot)\\System32\\where.exe")
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        #endif
        process.arguments = [name]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        // `where` can report multiple matches (one per line); take the first non-empty one.
        return output
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
    }

    /// Runs Godot, waits for it to exit on its own, and returns its exit code.
    ///
    /// The test extension now tears itself down cleanly (the GDScript
    /// orchestrator frees the test runner node and quits the tree), so Godot
    /// exits normally and we just wait for it -- no completion-file polling or
    /// forced termination is needed.
    static func runGodot(
        _ godotPath: String,
        arguments: [String],
        cwd: String
    ) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: godotPath)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: cwd)
        process.standardOutput = FileHandle.standardOutput
        process.standardError = FileHandle.standardError
        do {
            try process.run()
        } catch {
            print("      Godot launch failed: \(error)")
            exit(1)
        }
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Resolves a user-supplied Godot path (either a binary or a macOS `.app` bundle).
    static func resolveGodotPath(_ rawPath: String) -> String? {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: rawPath) {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: rawPath, isDirectory: &isDir), !isDir.boolValue {
                return rawPath
            }
        }
        let bundleExecutable = (rawPath as NSString).appendingPathComponent("Contents/MacOS/Godot")
        if fm.isExecutableFile(atPath: bundleExecutable) {
            return bundleExecutable
        }
        return nil
    }

    static func parseArguments(_ args: [String]) -> (ignoreGodotExitCode: Bool, traits: [String], godotOverride: String?) {
        var ignoreGodotExitCode = false
        var traits: [String] = []
        var godotOverride: String? = nil

        var index = 1
        while index < args.count {
            let arg = args[index]
            if arg == "--ignore-godot-exit-code" {
                ignoreGodotExitCode = true
            } else if arg == "--traits" {
                guard index + 1 < args.count else {
                    print("      Missing value for --traits")
                    exit(1)
                }
                index += 1
                traits.append(contentsOf: args[index].split(separator: ",").map(String.init).filter { !$0.isEmpty })
            } else if arg.hasPrefix("--traits=") {
                let value = String(arg.dropFirst("--traits=".count))
                traits.append(contentsOf: value.split(separator: ",").map(String.init).filter { !$0.isEmpty })
            } else if arg == "--godot" {
                guard index + 1 < args.count else {
                    print("      Missing value for --godot")
                    exit(1)
                }
                index += 1
                godotOverride = args[index]
            } else if arg.hasPrefix("--godot=") {
                godotOverride = String(arg.dropFirst("--godot=".count))
            }
            index += 1
        }
        return (ignoreGodotExitCode, traits, godotOverride)
    }

    static func main() async {
        // Temporary CI workaround for Godot crashes during shutdown.
        // Without this option, a nonzero Godot exit code still fails the run.
        let parsed = parseArguments(CommandLine.arguments)
        let ignoreGodotExitCode = parsed.ignoreGodotExitCode
        let traits = parsed.traits
        let projectPath = "Tests/SwiftGodotTestProject"
        let resultsPath = "Tests/SwiftGodotTestProject/test_results.json"
        let extensionTarget = "SwiftGodotTestExtension"
        let buildConfiguration = "debug"

        let godotPath: String
        if let requested = parsed.godotOverride ?? ProcessInfo.processInfo.environment["GODOT"], !requested.isEmpty {
            guard let resolved = resolveGodotPath(requested) else {
                print("      Godot executable not found at: \(requested)")
                exit(1)
            }
            godotPath = resolved
        } else if let found = findExecutable("godot") {
            godotPath = found
        } else {
            print("      Godot not found in PATH (pass --godot <path> or set GODOT)")
            exit(1)
        }

        print("SwiftGodot Test Runner")
        print(String(repeating: "=", count: 60))

        let cwd = FileManager.default.currentDirectoryPath
        let absoluteProjectPath = projectPath.hasPrefix("/") ? projectPath : "\(cwd)/\(projectPath)"
        let absoluteResultsPath = resultsPath.hasPrefix("/") ? resultsPath : "\(cwd)/\(resultsPath)"
        print("\nPaths:")
        print("  Working directory: \(cwd)")
        print("  Project path:      \(absoluteProjectPath)")
        print("  Results path:      \(absoluteResultsPath)")
        print("  Extension target:  \(extensionTarget)")
        print("  Build config:      \(buildConfiguration)")
        print("  Traits:            \(traits.isEmpty ? "none" : traits.joined(separator: ", "))")
        print("  Godot binary:      \(godotPath)")

        // Find swift executable from PATH
        guard let swiftPath = findExecutable("swift") else {
            print("      Swift not found in PATH")
            exit(1)
        }

        // 1. Build the test extension and dependencies
        print("\n[1/5] Building test extension...")
        let products = [extensionTarget, swiftGodotProductName, swiftGodotRuntimeProductName]
        for product in products {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: swiftPath)
            var buildArguments = ["build", "--product", product, "-c", buildConfiguration]
            if !traits.isEmpty {
                buildArguments.append(contentsOf: ["--traits", traits.joined(separator: ",")])
            }
            process.arguments = buildArguments
            process.currentDirectoryURL = URL(fileURLWithPath: cwd)
            process.standardOutput = FileHandle.standardOutput
            process.standardError = FileHandle.standardError
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    print("      Build failed for \(product)")
                    exit(1)
                }
            } catch {
                print("      Build failed: \(error)")
                exit(1)
            }
        }
        print("      Build successful")

        // 2. Copy built libraries to Godot project
        print("\n[2/5] Copying libraries to test project...")
        let fm = FileManager.default
        let destDir = "\(projectPath)/bin"
        do {
            try fm.createDirectory(atPath: destDir, withIntermediateDirectories: true)
        } catch {
            print("      Failed to create bin directory: \(error)")
            exit(1)
        }

        #if os(macOS)
        let libPrefix = "lib"
        let libExt = "dylib"
        #if arch(arm64)
        let platformDir = "arm64-apple-macosx"
        #else
        let platformDir = "x86_64-apple-macosx"
        #endif
        #elseif os(Linux)
        let libPrefix = "lib"
        let libExt = "so"
        #if arch(arm64)
        let platformDir = "aarch64-unknown-linux-gnu"
        #else
        let platformDir = "x86_64-unknown-linux-gnu"
        #endif
        #elseif os(Windows)
        let libPrefix = ""
        let libExt = "dll"
        let platformDir = "x86_64-unknown-windows-msvc"
        #else
        let libPrefix = "lib"
        let libExt = "dylib"
        let platformDir = ""
        #endif

        let libraryNames = [extensionTarget, swiftGodotProductName, swiftGodotRuntimeProductName]
        let platformBuildDir = ".build/\(platformDir)/\(buildConfiguration)"
        let simpleBuildDir = ".build/\(buildConfiguration)"

        for name in libraryNames {
            let libName = "\(libPrefix)\(name).\(libExt)"
            let platformSource = "\(platformBuildDir)/\(libName)"
            let simpleSource = "\(simpleBuildDir)/\(libName)"

            // Both locations can exist at once: `.build/<triple>/<config>` is where the
            // classic build system wrote, `.build/<config>` is a symlink maintained by
            // the current one. Preferring the first unconditionally means a leftover
            // directory silently wins forever, and the tests then run against a stale
            // library — passing or failing for reasons that have nothing to do with the
            // working tree. Take whichever was built most recently.
            let candidates = [platformSource, simpleSource].filter { fm.fileExists(atPath: $0) }

            guard let source = candidates.max(by: { lhs, rhs in
                modificationDate(of: lhs, fm) < modificationDate(of: rhs, fm)
            }) else {
                print("      Library not found: \(platformSource) or \(simpleSource)")
                exit(1)
            }

            let dest = "\(destDir)/\(libName)"
            do {
                if fm.fileExists(atPath: dest) {
                    try fm.removeItem(atPath: dest)
                }
                try fm.copyItem(atPath: source, toPath: dest)
                print("      Copied \(libName)")
            } catch {
                print("      Copy failed: \(error)")
                exit(1)
            }
        }
        print("      Copy successful")

        #if os(Windows)
        // Godot's `open_dynamic_library` on Windows uses LoadLibraryExW with the
        // LOAD_LIBRARY_SEARCH_* flags, which ignore the PATH environment variable.
        // So the Swift runtime DLLs the extension links against must sit next to it
        // in `bin/`, even though they are on PATH for normal execution. Without this
        // the extension fails to load with "Error 126: The specified module could
        // not be found." We locate each DLL on PATH (via `where`) and copy it in.
        let runtimeDLLs = [
            "swiftCore.dll", "swiftCRT.dll", "swiftWinSDK.dll",
            "swift_Concurrency.dll", "swift_StringProcessing.dll", "swift_RegexParser.dll",
            "swiftRegexBuilder.dll", "swiftSwiftOnoneSupport.dll", "swiftDispatch.dll",
            "swiftDistributed.dll", "swiftObservation.dll", "swiftRemoteMirror.dll",
            "swiftSynchronization.dll",
            "Foundation.dll", "FoundationNetworking.dll", "FoundationXML.dll",
            "FoundationEssentials.dll", "FoundationInternationalization.dll",
            "_FoundationICU.dll",
            "BlocksRuntime.dll", "dispatch.dll",
        ]
        var copiedRuntime = 0
        for dll in runtimeDLLs {
            guard let source = findExecutable(dll) else { continue }
            let dest = "\(destDir)/\(dll)"
            do {
                if fm.fileExists(atPath: dest) {
                    try fm.removeItem(atPath: dest)
                }
                try fm.copyItem(atPath: source, toPath: dest)
                copiedRuntime += 1
            } catch {
                print("      Warning: failed to copy runtime \(dll): \(error)")
            }
        }
        print("      Copied \(copiedRuntime) Swift runtime DLLs")
        #endif

        // 3. Import project (needed to register the extension's nodes, e.g.
        //    TestRunnerNode, before the main scene loads).
        print("\n[3/5] Importing Godot project...")
        // Load the extension at startup, even on the first import. If the file
        // scan finds it later, Godot can generate its docs during shutdown.
        let cache = "\(absoluteProjectPath)/.godot"
        let extensionList = "\(cache)/extension_list.cfg"
        if !fm.fileExists(atPath: extensionList) {
            do {
                try fm.createDirectory(atPath: cache, withIntermediateDirectories: true)
                try "res://SwiftTests.gdextension\n".write(toFile: extensionList, atomically: true, encoding: .utf8)
            } catch {
                print("      Could not create the extension list: \(error)")
                exit(1)
            }
        }
        let importExitCode = runGodot(
            godotPath,
            arguments: ["--headless", "--import", "--path", absoluteProjectPath],
            cwd: absoluteProjectPath
        )
        guard importExitCode == 0 else {
            print("      Godot import failed with code: \(importExitCode)")
            exit(importExitCode)
        }
        print("      Import successful")

        // 4. Launch Godot to run the tests. The orchestrator writes the results
        //    JSON and quits the tree cleanly when the run completes, so we just
        //    wait for Godot to exit.
        print("\n[4/5] Running tests in Godot...")
        try? fm.removeItem(atPath: absoluteResultsPath) // clear stale results
        let godotExitCode = runGodot(
            godotPath,
            arguments: ["--headless", "--verbose", "--path", absoluteProjectPath],
            cwd: absoluteProjectPath
        )
        print("      Godot finished with code: \(godotExitCode)")

        // 5. Read and report results
        print("\n[5/5] Reading results...")
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: absoluteResultsPath))
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let results = try decoder.decode(TestResults.self, from: data)

            print("\n" + String(repeating: "=", count: 60))
            print("Test Results")
            print(String(repeating: "=", count: 60))

            for suite in results.suites {
                print("\n\(suite.name):")
                for test in suite.tests {
                    let icon = test.status == .passed ? "+" : (test.status == .failed ? "x" : "-")
                    let duration = test.duration >= 1.0 ? String(format: "%.2fs", test.duration) : String(format: "%.2fms", test.duration * 1000)
                    print("  [\(icon)] \(test.name) (\(duration))")
                    if let failure = test.failure {
                        print("      \(failure.message)")
                        print("      at \(failure.file):\(failure.line)")
                    }
                }
            }

            let totalDuration = results.duration >= 1.0 ? String(format: "%.2fs", results.duration) : String(format: "%.2fms", results.duration * 1000)
            print("\n" + String(repeating: "-", count: 60))
            print("Summary: \(results.summary.passed) passed, \(results.summary.failed) failed, \(results.summary.skipped) skipped")
            print("Total time: \(totalDuration)")
            print(String(repeating: "=", count: 60))

            // Only ignore the exit code after we have decoded the test results.
            if ignoreGodotExitCode && godotExitCode != 0 {
                print("      Warning: ignoring Godot exit code \(godotExitCode) because --ignore-godot-exit-code is set. Using test results.")
            }
            let testExitCode: Int32 = results.summary.failed > 0 ? 1 : 0
            exit(godotExitCode != 0 && !ignoreGodotExitCode ? godotExitCode : testExitCode)
        } catch {
            print("      Failed to read results: \(error)")
            print("      Godot exit code was: \(godotExitCode)")
            exit(godotExitCode != 0 ? godotExitCode : 1)
        }
    }
}

/// Last-modified time of a file, or the distant past when it cannot be read.
///
/// Used to pick the freshest of several candidate build outputs.
private func modificationDate(of path: String, _ fm: FileManager) -> Date {
    let attributes = try? fm.attributesOfItem(atPath: path)
    return attributes?[.modificationDate] as? Date ?? .distantPast
}
