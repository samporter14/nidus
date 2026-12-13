//
//  RenderStubs.swift
//  Nidus
//
//  The screenshot and render harness (RenderSurfaces.swift, the *Render*.swift
//  files, `--demo`) is built only in debug, where NIDUS_RENDERS is defined
//  (Package.swift). The app that ships keeps just these answers, so the few
//  checks elsewhere ("is a render running?") read the same in both.
//

#if !NIDUS_RENDERS
enum RenderSurfaces {
    nonisolated static var isActive: Bool { false }
}

enum CaptureSurfaces {
    nonisolated static var isActive: Bool { false }
}
#endif
