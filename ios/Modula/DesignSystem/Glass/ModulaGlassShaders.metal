#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// The in-app browser's Metal warp shader (modulaGlassWarp) was removed with
// the snapshot warp (browser speed PR 3): the morph now runs over the live
// WKWebView with real iOS 26 `glassEffect`, which a custom shader cannot
// rasterise. This file stays as the home for future stitchable shaders.
