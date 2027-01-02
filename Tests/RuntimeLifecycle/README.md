# Runtime lifecycle checks

Use Godot 4.7 or later.

Build the six dynamic products from this fixture package. Use a separate
scratch directory. Each fixture uses the root package's dynamic SwiftGodot
product. Thus A and B use the same runtime instance.

```sh
swift build --package-path Tests/RuntimeLifecycle --scratch-path .build/lifecycle-fixtures
fixture_bin=$(swift build --package-path Tests/RuntimeLifecycle --scratch-path .build/lifecycle-fixtures --show-bin-path)
scripts/test-runtime-lifecycle --bin-path "$fixture_bin" --godot /path/to/godot --output-dir /tmp/lifecycle-fixed
```

Set `LIFECYCLE_MULTI_PROCESS=1` for both build commands to build the fixtures with
the `with_multi_process` trait. Use a different scratch directory for that build.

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
output in a log file for each scenario, such as `defaults.log`. It saves exit codes
and check results in `results.json`. The default timeout is 90 seconds per process.

Use `--scenario` with `defaults`, `unload`, `modules`, `shutdown`, `kept` or
`late` to run one check. The default, `--scenario all`, runs all six checks.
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

Godot 4.8 can try to display this warning before it loads the warning icon.
The runner accepts one nested `add_image` error immediately after this ClassDB
warning. The log retains the complete diagnostic. Other errors fail the check.

This fixture uses a manual entry point, as the ManualExtension sample does.
It registers the Resource before the Node at the scene initialization stage.
Its deinitialization hook leaves both classes registered, so SwiftGodot must
unregister them at scene deinitialization. The removal of the Node class drops
the cached Resource default. SwiftGodot must release that Resource before it
unregisters the Resource class. The process must leak no ObjectDB instances, and
no extension class can be registered at exit.

The kept check runs the same project with `LIFECYCLE_KEEP_CLASSES` set. The
fixture then creates a `LifecycleDefaultNode` and never frees it. SwiftGodot
cannot unregister a class that has instances, so both classes stay registered.
Thus Godot releases the cached Resource default during final ClassDB cleanup,
after it deletes MessageQueue. This is the path of the original shutdown crash.
With Godot 4.8, the log must name `LifecycleDefaultNode` as still registered at
exit. That shows that the check reached this path. Godot 4.7 does not print that
warning. This check permits ObjectDB leaks.

The unload check loads extension A, then extension B. It creates and frees a
node from A. Both nodes create 16 native Resources and return their instance
IDs. Each local Swift reference is then released. After eight frames, all IDs
must be invalid. The check repeats with B after A is unloaded and after A is
loaded again.
Both extensions also have a class named `LifecycleShared`. Godot takes it from A,
which loads first, and SwiftGodot skips the one from B. When B is unloaded before
A, the class must remain until A is unloaded.
Then A and B are unloaded. All their classes must be absent from ClassDB.
At the end, the check loads `LifecycleDefaultExtension`, reads the cached Resource
default of its Node class, and unloads it. SwiftGodot must release that Resource
before it unregisters the Resource class, although the engine keeps running.
The log must contain `LIFECYCLE_UNLOAD_OK`.
The runner also rejects any native ObjectDB leak warning from this check.
Before A is unloaded the first time, both extensions wrap one Resource that the
script holds. In multi-process mode, the Resource then has a binding for each
extension, and Godot must be able to free both with the Resource.

In the kept check, Godot releases its cached default after it deletes
MessageQueue. The shutdown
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

The shutdown check also runs the game for five frames. Its extension uses the
macro entry point and a hook. The hook prints `LIFECYCLE_CLASS` lines that show
which classes are registered at the scene and servers deinitialization. The
check covers these cases:

- `LifecycleHookHeld` is in the macro's type list, and the hook drops its last
  instance. The class must be registered until then.
- `LifecycleLateObject` is registered while the game runs. It must also be
  registered until the scene hook drops its last instance.
- `LifecycleHookChild` is registered by the hook. Its parent is in the macro's
  type list. Both must be unregistered.
- `LifecycleBusEffect` has an instance on an AudioServer bus. Godot releases it
  after the servers deinitialization, so the class must still be registered then.
  The release is too late for SwiftGodot to finish. Thus the check permits two
  leaked instances, the effect and its `AudioEffectInstance`, and permits this
  class to be registered at exit.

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
that Godot deletes after the servers deinitialization level. Their wrappers
deinitialize after deferred releases stop.

The runtime must release these objects at the core deinitialization level:

- An `InputEventKey` that `InputMap` holds.
- An `InputEventShortcut` that `InputMap` holds. It holds a `Shortcut`, which
  holds a second `InputEventKey`, also in its metadata. When the runtime
  destroys the event, Godot drops the `Shortcut` and then the key. The runtime
  must release them too.
- A `Translation` that `TranslationServer` holds.

The runtime must not destroy a `LifecycleLateTranslation`, a Swift subclass of
`Translation`. Its class stays registered, and Godot 4.8 prints a warning about it.

`InputMap` also holds an `InputEventShortcut` whose key has a GDScript. Godot 4.8
removes the script from the key before it deletes the script language, so the
runtime must release these objects too. Godot 4.7 doesn't, and the destructor of
the key's script instance then uses the deleted language. There the runtime must
not destroy them, and the script also keeps a `GDScriptNativeClass`.

The process must exit with status zero and print `LIFECYCLE_LATE_READY`. The
fixture prints the ID of each object that must stay after `LIFECYCLE_LATE_KEPT:`,
and the IDs of the scripted ones after `LIFECYCLE_LATE_SCRIPTED:`. Godot must report exactly those instances as leaked.
