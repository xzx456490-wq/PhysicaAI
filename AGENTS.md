# Physica AI development instructions

Read README.md, docs/项目计划书.md, docs/测试与验收报告.md and docs/DOTS_HANDOFF.md before changing the project. The user's latest requirements below supersede earlier layout suggestions in the original plan.

## Non-negotiable product requirements

- Native Godot 4.5.2 standard + GDScript desktop application. Do not replace with a website, WebView, Electron or other web wrapper.
- The 3D scene fills the window. The ONLY application interface is one chat box at the bottom. No top toolbars, sidebars, permanent inspector, library, floating settings or separate chart panels. Settings and charts remain inside the chat flow.
- Visual quality is a core acceptance criterion, with Universe Sandbox as a reference for ambition. Do not lower quality because this is coursework. Keep Forward+; prefer native Metal on Apple Silicon. Do not silently fall back to Compatibility/OpenGL to make a cloud screenshot pass.
- Keep high-resolution textured celestial bodies, PBR, custom sun/corona/atmosphere/cloud/ring/sky/trail shaders, HDR/bloom/tonemapping and near/far camera navigation. Plain flat-color spheres are not acceptable final celestial bodies.
- Physics and visuals must remain separate. Read actual model positions for trajectories; never substitute prerecorded animation, ideal orbit curves or invented measurements. Visual radius, decorative rotation and scattering do not change model masses or integration.
- Preserve unrelated files. No paid assets or purchases. Keep asset credits and texture-manifest.json. Do not remove high-quality assets simply to shrink a commit.
- Never hardcode, print or commit API secrets. Model credentials are session-memory only. Do not use existing credentials or paid model requests unless the user requests live model testing. Current accepted scope is configurable endpoints + localhost HTTP fixture.

## Implementation map

- scripts/simulation.gd: 64-bit scalar arrays; Newton/softened gravity and Velocity Verlet, Lorenz/double-pendulum RK4, actual statistics.
- scripts/lab.gd: native 3D scene and Godot rigid-body bridge, pause/resume velocity preservation, camera input, real trajectory points.
- scripts/celestial.gd and shaders/: GPU visual layer. Do not feed decorative states back into physics.
- scripts/tool_router.gd: one allowlisted, type/range-validated tool route for AI and local commands. Reject invalid requests before mutation.
- scripts/ai_client.gd: actual non-streaming Chat Completions tool-call round trips; bounded tools/rounds, real-wall-clock timeout independent of simulation speed, no credential persistence.
- scripts/storage.gd: validated JSON saves and measured report/CSV output. Reject malformed loads without replacing the current experiment.
- scripts/main.gd: immersive viewport and the single bottom chat UI.

## Verification and handoff

Inspect OS, architecture, Godot version and actual renderer before claiming the app can run. For a fresh checkout use tools/bootstrap_godot.py and tools/dev.py; Linux needs a Linux Godot binary, not the ignored local Mac app.

Run checks appropriate to the change. Physics/tool/storage changes use `python3 tools/dev.py test`; HTTP/client changes additionally use `python3 tools/dev.py api-test`. Visual changes need actual native screenshots and actual completed-draw-frame measurement via tests/visual_test.gd. Initial import of 8K textures with high-quality BPTC/ASTC+mipmaps takes time; preserve those settings.

A headless physics pass does not validate the visual result. Cloud Linux/Vulkan measurements do not validate macOS/Metal, M5 performance or Windows runtime behavior. Report these separately. Current local evidence is in records/; historical measurements are not proof of later changes.

Use a focused branch and open a PR for future changes. Explain what changed and what actually ran. Do not auto-merge or force-push shared branches. Do not claim a successful real-LLM connection: only the localhost protocol fixture was tested so far.
