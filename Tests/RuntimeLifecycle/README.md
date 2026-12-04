# Runtime lifecycle checks

Use Godot 4.7 or later.

Build the four dynamic products from this fixture package. Use a separate
scratch directory. Each fixture uses the root package's dynamic SwiftGodot
product. Thus A and B use the same runtime instance.

```sh
swift build --package-path Tests/RuntimeLifecycle --scratch-path .build/lifecycle-fixtures
fixture_bin=$(swift build --package-path Tests/RuntimeLifecycle --scratch-path .build/lifecycle-fixtures --show-bin-path)
scripts/test-runtime-lifecycle --bin-path "$fixture_bin" --godot /path/to/godot --output-dir /tmp/lifecycle-fixed
```

On macOS, check the link dependencies before the test:

```sh
otool -L "$fixture_bin/libLifecycleExtensionA.dylib"
otool -L "$fixture_bin/libLifecycleExtensionB.dylib"
```

Both outputs must include the same `libSwiftGodot.dylib`. On Linux, use
`ldd` on each `.so` file. Root-package target dependencies can include a
separate static runtime in each fixture. Do not use that package arrangement
for this check.

The runner copies all shared libraries from `--bin-path` to each temporary
project. It deletes each temporary project after the check. It saves process
output in `defaults.log`, `unload.log` and `modules.log`. It saves exit codes and check results
in `results.json`. The default timeout is 90 seconds per process.

Use `--scenario defaults`, `--scenario unload` or `--scenario modules` to run
one check; the default, `--scenario all`, runs all three.
Use `--timeout SECONDS` to change the timeout.

The defaults check starts the headless editor. The main scene contains a
`LifecycleDefaultNode` with a custom Resource instance as its property default.
Godot reads the default through ClassDB. The editor
must complete its import and exit with status zero. The runner uses
`--headless --editor --import` so the first filesystem scan can finish. The
log must contain this native warning:

```text
Instantiated LifecycleDefaultResource used as default value for LifecycleDefaultNode's "data" property.
```

This fixture uses a manual entry point, as the ManualExtension sample does.
It registers the Resource before the Node at the scene initialization stage.
Its deinitialization hook leaves both classes registered. Thus Godot releases
the cached Resource default during final ClassDB cleanup. The generated
entry point would unregister the class at scene deinitialization and release
the default too early to reproduce this crash.

The unload check loads extension A, then extension B. It creates and frees a
node from A. Both nodes create 16 native Resources and return their instance
IDs. Each local Swift reference is then released. After eight frames, all IDs
must be invalid. The check repeats with B after A is unloaded and after A is
loaded again.
The check then unloads A and B. Both classes must be absent from ClassDB.
The log must contain `LIFECYCLE_UNLOAD_OK`.
The runner also rejects any native ObjectDB leak warning from this check.

The defaults check permits one cached default reference left at process exit.
Godot releases its cached default after it deletes MessageQueue. The shutdown
guard skips the wrapper's late native release so it cannot queue work on the
deleted MessageQueue. The final native reference remains until process exit.

The unload check verifies that this guard leaves deferred releases enabled
while the main loop still exists. Unloading A must not stop B from releasing
its resources. All 64 probe resources must be released, with no ObjectDB leak
warning at exit.

To check a version with the shutdown crash, use:

```sh
scripts/test-runtime-lifecycle --bin-path /path/to/baseline/bin --godot /path/to/godot --output-dir /tmp/lifecycle-baseline --scenario defaults --expect-shutdown-crash
```

This mode requires a process crash, the native defaults warning, and deferred
release evidence. A crash without that evidence fails the check.
Use a Godot executable that prints crash backtraces. Keep Swift symbols in the
build so the runner can identify the deferred release path.

On macOS, the runner also waits up to 10 seconds for a DiagnosticReports `.ips`
file with the Godot process ID. It copies that report to the output directory
and records the triggered thread's symbols in the log and `results.json`.
The stack must show deferred call scheduling and Resource or wrapper release.

To check a version with the extension unload leak, use:

```sh
scripts/test-runtime-lifecycle --bin-path /path/to/guard/bin --godot /path/to/godot --output-dir /tmp/lifecycle-guard --scenario unload --expect-unload-leak
```

This mode requires exit status 2 and `LIFECYCLE_UNLOAD_LEAK`. Other assertion
failures use exit status 1. Timeouts and script errors always fail the check.
The expected-failure options can be combined with `--scenario all`.

The modules check runs the game, not the editor, for five frames. Its main
scene contains a `LifecycleScriptHolder`, which compiles a GDScript and attaches
it to a RefCounted. Godot keeps both alive until late in shutdown, after the
scene tree is freed and the MessageQueue is flushed for it. Their Swift
wrappers are released then and queue the release of the native script. Godot
uninitializes the GDScript module before its final MessageQueue flush, and
releasing a GDScript locks `GDScriptLanguage`'s mutex. The runtime must release
queued objects while each level's modules still exist. The process must exit
with status zero, print `LIFECYCLE_MODULES_READY`, and leak no ObjectDB
instances.

To check a version with the module shutdown crash, use:

```sh
scripts/test-runtime-lifecycle --bin-path /path/to/baseline/bin --godot /path/to/godot --output-dir /tmp/lifecycle-modules-baseline --scenario modules --expect-module-crash
```

This mode requires a process crash with `releasePendingObjects` in Godot's
crash backtrace.
