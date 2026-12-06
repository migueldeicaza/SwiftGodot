# Runtime lifecycle checks

Use Godot 4.7 or later.

Build the five dynamic products from this fixture package. Use a separate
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
output in `defaults.log`, `unload.log`, `modules.log` and `late.log`. It saves exit codes
and check results in `results.json`. The default timeout is 90 seconds per process.

Use `--scenario defaults`, `--scenario unload`, `--scenario modules` or
`--scenario late` to run one check. The default, `--scenario all`, runs all
four checks.
`--scenario both` is an alias of `all`.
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
scene contains a `LifecycleScriptHolder`. The holder compiles a GDScript and
attaches it to a RefCounted. Godot keeps both objects alive until late in
shutdown. At that time, Godot has freed the scene tree and flushed the
MessageQueue. Then Godot releases the Swift wrappers, and each wrapper queues
the release of its native object. Godot uninitializes the GDScript module
before its final MessageQueue flush. The release of a GDScript locks the mutex
of `GDScriptLanguage`. Thus the runtime must release the queued objects while
the modules of each level still exist. The process must exit with status zero,
print `LIFECYCLE_MODULES_READY`, and leak no ObjectDB instances. The fixture
project flushes stdout on each print, so a crash cannot discard the marker.

To check a version with the module shutdown crash, use:

```sh
scripts/test-runtime-lifecycle --bin-path /path/to/baseline/bin --godot /path/to/godot --output-dir /tmp/lifecycle-modules-baseline --scenario modules --expect-module-crash
```

This mode requires a process crash with `releasePendingObjects` in the crash
backtrace. The runner reads Godot's backtrace and, on macOS, the crash report.
The crash report has symbols when Godot prints none.
The `module_release_evidence` key in `results.json` records this evidence.

The late check runs the game for five frames, with `--verbose`. Its main scene
contains a `LifecycleLateHolder`. The holder gives objects to Godot singletons
that Godot deletes after the servers deinitialization level. `InputMap` gets an
`InputEventKey` and an `InputEventShortcut`. The shortcut event holds a
`Shortcut`, and the `Shortcut` holds a second `InputEventKey`.
`TranslationServer` gets a `Translation` and a `LifecycleLateTranslation`, a
Swift subclass of `Translation`. Their wrappers deinitialize after deferred
releases stop. The runtime must release the framework objects at the core
deinitialization level. When the runtime destroys the shortcut event, Godot
drops the `Shortcut` and then its event. The runtime must release them too.
The runtime must not destroy the Swift class instance, because Godot has
unregistered its class. The process must exit with status zero and print
`LIFECYCLE_LATE_READY`. Godot must report one leaked instance, with the ID
that the fixture prints after `LIFECYCLE_LATE_KEPT:`. Godot prints no class
name for that instance, because the class is unregistered.
