// The helper processes Chromium starts: renderers, the GPU process, network
// and other utilities. Each runs sandboxed and loads the engine from the app.

#include "include/cef_app.h"
#include "include/cef_sandbox_mac.h"
#include "include/wrapper/cef_library_loader.h"

int main(int argc, char *argv[]) {
    CefScopedSandboxContext sandbox;
    if (!sandbox.Initialize(argc, argv)) return 1;
    CefScopedLibraryLoader library;
    if (!library.LoadInHelper()) return 1;
    CefMainArgs args(argc, argv);
    return CefExecuteProcess(args, nullptr, nullptr);
}
