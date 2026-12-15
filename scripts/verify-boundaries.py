from pathlib import Path
import json,re
root = Path(__file__).resolve().parent.parent
violations = []
for p in (root / 'ios/Modula').rglob('*'):
    if p.suffix not in {'.swift', '.h', '.m', '.mm'}: continue
    source = p.read_text()
    if 'ModuleRuntime' not in p.parts and re.search(r'(?:import React|#import.*React)', source):
        violations.append(f'RN import outside ModuleRuntime: {p}')
for p in [root/'package.json', root/'runtime/package.json']:
    data=json.loads(p.read_text())
    for name in data.get('dependencies', {}):
        if name.startswith('expo') or name.startswith('@react-navigation'):
            violations.append(f'Forbidden application host dependency: {name}')
project = (root/'ios/Modula.xcodeproj/project.pbxproj').read_text()
if re.search(r'MODULA_INCLUDE_EXPERIMENTAL_NODUS\s*=\s*1\s*;', project):
    violations.append('Experimental Nodus model is forced into an Xcode build')
for p in (root/'ios/Modula').rglob('*'):
    if p.name in {'model.safetensors', 'game.tgz'}:
        violations.append(f'Optional package is bundled in Native source: {p}')
assert json.loads((root/'runtime/package.json').read_text())['dependencies']['react-native'] == '0.87.1'
assert not (root/'android').exists()
# t169u component unification: one segmented control, one sheet style, no accent action buttons.
SEGMENTED_HOME = 'ModulaTabsAndSpaces.swift'
SHEET_HOMES = {'ModulaGlass.swift', 'ModulaSheet.swift'}
unification_rules = [
    (r'\.pickerStyle\(\.segmented\)', 'system segmented Picker (use ModulaSegmentedControl)', set()),
    (r'\b(?:ModulaTabStrip|ModulaTabIndicator|ModulaEffectTabs|DiscoverScopeGlass|MessagesGlassScopeControl|ModulaMetricPicker)\b', 'removed bespoke segmented variant', set()),
    (r'matchedGeometryEffect\(id:\s*"[^"]*(?:pill|tab|segment|chip|scope|filter|thumb|mode)', 'bespoke sliding selection indicator', {SEGMENTED_HOME}),
    (r'modulaAccentCTA|\.borderedProminent\b', 'accent-filled action button (use .modulaPrimary / modulaPrimaryCTA)', set()),
    (r'\.tint\((?:app|environment)\.appearance\.liveAccent\)', 'accent-tinted control', set()),
    (r'modulaGlass\([^\n]*tint:\s*(?:app\.appearance\.liveAccent|accent)\b[^\n]*prominent:\s*true', 'accent-filled glass button', set()),
    (r'\.presentationCornerRadius\(', 'bespoke sheet corner radius (use modulaSheetStyle)', set()),
    (r'\.presentationDragIndicator\(', 'bespoke sheet grabber (use modulaSheetStyle)', SHEET_HOMES),
]
for p in (root / 'ios/Modula').rglob('*.swift'):
    code = '\n'.join('' if line.lstrip().startswith('//') else line for line in p.read_text().split('\n'))
    for pattern, label, allowed in unification_rules:
        if p.name in allowed: continue
        for m in re.finditer(pattern, code):
            line = code.count('\n', 0, m.start()) + 1
            violations.append(f'Component unification: {label}: {p.relative_to(root)}:{line}')
# M04 (native audit 2026-12-10): UIApplication.openSettingsURLString opens
# Modula's own page in iOS Settings, and iOS offers no public link to
# Accessibility. Copy must name that destination honestly and give the manual
# Settings then Accessibility path; a private or undocumented settings URL is
# never the fix. The exact old label is pinned so it cannot quietly return.
ios_settings_rules = [
    (r'App-Prefs\s*:', 'private iOS settings URL (App-Prefs)'),
    (r'(?<![\w-])prefs:root\b', 'private iOS settings URL (prefs:root)'),
    (r'settings-navigation\s*:', 'private iOS settings URL (settings-navigation)'),
    (r'Open iOS Accessibility Settings', 'label promising iOS Accessibility, which no public iOS link opens'),
]
for p in (root / 'ios/Modula').rglob('*'):
    if p.suffix not in {'.swift', '.h', '.m', '.mm'}: continue
    code = '\n'.join('' if line.lstrip().startswith('//') else line for line in p.read_text().split('\n'))
    for pattern, label in ios_settings_rules:
        for m in re.finditer(pattern, code, re.IGNORECASE):
            line = code.count('\n', 0, m.start()) + 1
            violations.append(f'iOS settings honesty: {label}: {p.relative_to(root)}:{line}')
# RN host v1 (docs/architecture/rn-host-v1.md): bundled module source gets
# no ambient network or native escape hatch. This is a first-party source
# lint, NOT a sandbox -- RN still provides these globals at runtime, which
# is why only trusted bundled code may ship. The one Linking call is the
# Vault link-preview block, whose URL is scheme-checked in blocks.ts
# (safeLink) and opened only on a user tap; any other file fails.
rn_forbidden = [
    (r'\bfetch\s*\(', 'fetch'),
    (r'\bXMLHttpRequest\b', 'XMLHttpRequest'),
    (r'\bWebSocket\b', 'WebSocket'),
    (r'\bNativeModules\b', 'NativeModules'),
    (r'\bTurboModuleRegistry\b', 'TurboModuleRegistry'),
    (r'\brequireNativeComponent\b', 'requireNativeComponent'),
    (r'\beval\s*\(', 'eval'),
    (r'\bnew\s+Function\s*\(', 'new Function'),
    (r'\bLinking\b', 'Linking'),
]
rn_allowed = {
    ('runtime/src/ui/components.tsx', 'Linking'),
    ('packages/host-bridge/src/specs/NativeModulaHost.ts', 'TurboModuleRegistry'),
}
for base in (root / 'runtime/src', root / 'packages'):
    for p in base.rglob('*'):
        if p.suffix not in {'.ts', '.tsx'}: continue
        rel = p.relative_to(root).as_posix()
        code = '\n'.join('' if line.lstrip().startswith('//') else line for line in p.read_text().split('\n'))
        for pattern, label in rn_forbidden:
            if (rel, label) in rn_allowed: continue
            for m in re.finditer(pattern, code):
                line = code.count('\n', 0, m.start()) + 1
                violations.append(f'RN ambient {label} outside the governed bridge: {rel}:{line}')

# Shared bottom sheet, step 0 (plan: ~/workspace/modules-bottom-sheet/PLAN.md §4):
# report-only sheet-boundary rules. These collect into `sheet_violations`
# and are PRINTED, never added to `violations`, so they cannot fail the
# build or CI. Tighten per family at step 5, repo-wide at step 6.
#   (a) inline `.presentationDetents(` outside ModulaSheet.swift
#   (b) hand-drawn grabber `Capsule().frame(width: 36-46, height: 5)` outside ModulaSheet.swift
#   (c) `ModulaPageTitle` trailing closures with a bare `Image(systemName: "plus")`
#       circle or any Button that is not ModulaCloseButton / .modulaPrimary
SHEET_HOME = 'ModulaSheet.swift'
sheet_violations = []


def _mask_swift(source):
    """Blank out Swift string literals and comments, preserving offsets and
    newlines, so structural scans never match inside them. A string literal
    (including any \\(...\\) interpolation, which is balanced inside the
    string) is masked whole, so delimiter balance is preserved."""
    out = list(source)
    i, n = 0, len(source)
    while i < n:
        c = source[i]
        if c == '/' and i + 1 < n and source[i + 1] == '/':
            j = source.find('\n', i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = ' '
            i = j
        elif c == '/' and i + 1 < n and source[i + 1] == '*':
            depth = 1
            j = i + 2
            while j < n and depth:
                if source[j:j + 2] == '/*':
                    depth += 1
                    j += 2
                elif source[j:j + 2] == '*/':
                    depth -= 1
                    j += 2
                else:
                    j += 1
            for k in range(i, min(j, n)):
                if out[k] != '\n':
                    out[k] = ' '
            i = j
        elif c == '"':
            if source[i:i + 3] == '"""':
                j = source.find('"""', i + 3)
                j = n if j < 0 else j + 3
            else:
                j = i + 1
                while j < n:
                    if source[j] == '\\':
                        j += 2
                        continue
                    if source[j] == '"':
                        j += 1
                        break
                    if source[j] == '\n':
                        break
                    j += 1
            for k in range(i, min(j, n)):
                if out[k] != '\n':
                    out[k] = ' '
            i = j
        else:
            i += 1
    return ''.join(out)


def _match_balanced(masked, start, open_c, close_c):
    """Index just past the delimiter matching the opener at `start`, or None.
    Call on masked source only (no strings/comments left to confuse it)."""
    depth = 0
    for i in range(start, len(masked)):
        ch = masked[i]
        if ch == open_c:
            depth += 1
        elif ch == close_c:
            depth -= 1
            if depth == 0:
                return i + 1
    return None


def _sheet_line(masked, offset):
    return masked.count('\n', 0, offset) + 1


def _button_end(masked, start):
    """End index (exclusive) of the Button starting at `start`, or None.
    Covers `Button { }`, `Button(action:) { }`, `Button("title") { }` and
    `Button { } label: { }`."""
    i = start + len('Button')
    n = len(masked)
    while i < n and masked[i] in ' \t\n':
        i += 1
    if i >= n:
        return None
    if masked[i] == '(':
        end = _match_balanced(masked, i, '(', ')')
        if end is None:
            return None
        i = end
        while i < n and masked[i] in ' \t\n':
            i += 1
        if i < n and masked[i] == '{':
            return _match_balanced(masked, i, '{', '}')
        return end
    if masked[i] == '{':
        end = _match_balanced(masked, i, '{', '}')
        if end is None:
            return None
        i = end
        while i < n and masked[i] in ' \t\n':
            i += 1
        if masked[i:i + 6] == 'label:':
            i += 6
            while i < n and masked[i] in ' \t\n':
                i += 1
            if i < n and masked[i] == '{':
                return _match_balanced(masked, i, '{', '}')
        return end
    return None


_sheet_files = sorted((root / 'ios/Modula').rglob('*.swift'))

# (a) Inline detents: the sizing choice lives in ModulaSheet.swift only.
# Two named exemptions (native audit 13, 2026-12-10), each as narrow as the
# call it covers and printed in the report rather than hidden:
#   - Living Studio: intentional U4-3 sizing ([.medium, .fraction(0.72)]
#     with background interaction) so the Moliboo stays visible above the
#     sheet. Only the Self.sheetDetents call in that file is exempt; any
#     other inline detent there is still reported.
#   - ModuleHost lifecycle lab: DEBUG-only tooling, never in a release
#     build. Only a call inside an #if DEBUG block in that file is exempt.
sheet_exemptions = []


def _inside_debug_block(masked, offset):
    """True when `offset` sits inside an #if DEBUG conditional. Conservative:
    an #else/#elseif branch never counts as DEBUG."""
    stack = []
    for line in masked[:offset].split('\n'):
        stripped = line.strip()
        if stripped.startswith('#if '):
            stack.append(stripped == '#if DEBUG')
        elif stripped.startswith(('#else', '#elseif')):
            if stack:
                stack[-1] = False
        elif stripped.startswith('#endif'):
            if stack:
                stack.pop()
    return any(stack)


def _sheet_exemption(p, masked, m):
    rel = p.relative_to(root).as_posix()
    if rel == 'ios/Modula/Features/MolibooStudio/MolibooLivingStudioView.swift' \
            and re.match(r'\.presentationDetents\(Self\.sheetDetents\)', masked[m.start():]):
        return 'Living Studio intentional U4-3 sizing with background interaction'
    if rel == 'ios/Modula/ModuleRuntime/ModuleHost.swift' and _inside_debug_block(masked, m.start()):
        return 'ModuleHost DEBUG-only lifecycle lab'
    return None


for p in _sheet_files:
    if p.name == SHEET_HOME:
        continue
    masked = _mask_swift(p.read_text())
    for m in re.finditer(r'\.presentationDetents\(', masked):
        exemption = _sheet_exemption(p, masked, m)
        if exemption:
            sheet_exemptions.append(
                f'Sheet boundary exemption ({exemption}): '
                f'{p.relative_to(root)}:{_sheet_line(masked, m.start())}')
            continue
        sheet_violations.append(
            f'Sheet boundary (report-only): inline .presentationDetents( outside ModulaSheet.swift: '
            f'{p.relative_to(root)}:{_sheet_line(masked, m.start())}')

# (b) Hand-drawn grabbers: Capsule().frame(width: 36-46, height: 5), same
# line or a `.fill(...)` chain away. The width band is the grabber family
# (ModulaSheet.swift:60 documents the folded 36 pt one); other Capsule
# frames (dividers, mascots) are not grabbers and are left alone.
_GRABBER_FRAME = re.compile(r'\.frame\(\s*width:\s*(?:3[6-9]|4[0-6])\s*,\s*height:\s*5(?:\.0)?\s*\)')
for p in _sheet_files:
    if p.name == SHEET_HOME:
        continue
    masked_lines = _mask_swift(p.read_text()).split('\n')
    for idx, line in enumerate(masked_lines):
        if 'Capsule()' not in line:
            continue
        window = '\n'.join(masked_lines[idx:idx + 6])
        m = _GRABBER_FRAME.search(window)
        if not m:
            continue
        frame_offset = window[:m.start()].count('\n')
        chain_ok = True
        for j in range(idx + 1, idx + frame_offset + 1):
            stripped = masked_lines[j].strip()
            if stripped and not stripped.startswith('.'):
                chain_ok = False
        if frame_offset and not masked_lines[idx + frame_offset].strip().startswith('.'):
            chain_ok = False
        if chain_ok:
            sheet_violations.append(
                f'Sheet boundary (report-only): hand-drawn Capsule grabber outside ModulaSheet.swift '
                f'(use ModulaSheetHandle): {p.relative_to(root)}:{idx + frame_offset + 1}')

# (c) ModulaPageTitle trailing closures: no bare plus circle, no button
# other than ModulaCloseButton / .modulaPrimary. `.modulaPrimary\b` (not a
# substring test) so `Color.modulaPrimaryFill` — the white + circle's fill —
# does NOT count as the shared primary style.
_PLUS_IMAGE = re.compile(r'Image\(systemName:\s*"plus"\)')
_BUTTON = re.compile(r'\bButton\s*[\({]')
_CLOSE_BUTTON = re.compile(r'\bModulaCloseButton\b')
_PRIMARY_STYLE = re.compile(r'\.modulaPrimary\b')
for p in _sheet_files:
    code = p.read_text()
    masked = _mask_swift(code)
    for m in re.finditer(r'\bModulaPageTitle\s*\(', masked):
        call_end = _match_balanced(masked, m.end() - 1, '(', ')')
        if call_end is None:
            continue
        j = call_end
        while j < len(masked) and masked[j] in ' \t\n':
            j += 1
        if j >= len(masked) or masked[j] != '{':
            continue
        close_end = _match_balanced(masked, j, '{', '}')
        if close_end is None:
            continue
        trailing = code[j:close_end]
        trailing_masked = masked[j:close_end]
        title_line = _sheet_line(masked, m.start())
        problems = []
        pm = _PLUS_IMAGE.search(trailing)
        if pm:
            problems.append(f'bare Image(systemName: "plus") circle at line '
                            f'{title_line + trailing.count(chr(10), 0, pm.start())}')
        for bm in _BUTTON.finditer(trailing_masked):
            bend = _button_end(trailing_masked, bm.start())
            if bend is None:
                continue
            button_text = trailing[bm.start():bend]
            if _CLOSE_BUTTON.search(button_text) or _PRIMARY_STYLE.search(button_text):
                continue
            problems.append(f'Button that is not ModulaCloseButton / .modulaPrimary at line '
                            f'{title_line + trailing_masked.count(chr(10), 0, bm.start())}')
        if problems:
            sheet_violations.append(
                f'Sheet boundary (report-only): ModulaPageTitle trailing closure with non-shared action '
                f'({"; ".join(problems)}): {p.relative_to(root)}:{title_line}')

print(f'Sheet boundary report (report-only, shared-sheet step 0): {len(sheet_violations)} violation(s)')
for item in sheet_violations:
    print(f'  - {item}')
print(f'Sheet boundary exemptions (named, audit 13): {len(sheet_exemptions)}')
for item in sheet_exemptions:
    print(f'  - {item}')
print('Sheet boundary report complete (report-only; does not fail the build)')

assert not violations, '\n'.join(violations)
print('Native/runtime ownership boundaries passed')
