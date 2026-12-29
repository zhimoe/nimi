## Design system tokens: density, typography roles, spacing, radii, and metrics.
##
## Directly implements `docs/design-system/README.md` (v0.1).

import std/math

type
  Density* = enum
    tdStandard
    tdCompact

  TextRole* = enum
    trTitle
    trHeading
    trBody
    trControl
    trAction
    trCaption
    trMono

  ButtonVariant* = enum
    bvSecondary  ## Default variant per spec
    bvPrimary
    bvGhost
    bvDanger
    bvLink

  BadgeTone* = enum
    btNeutral
    btAccent
    btSuccess
    btWarning
    btDanger

  TypeSpec* = object
    size*: float32
    lineHeight*: float32
    weight*: int
    bold*: bool
    mono*: bool

  UiMetrics* = object
    density*: Density
    textScale*: float32
    controlH*: float32      ## H: 32 (standard) / 28 (compact), scaled with textScale
    controlPadX*: float32   ## P: 12 (standard) / 8 (compact)
    rowH*: float32          ## R: 36 (standard) / 30 (compact), scaled with textScale
    toolbarH*: float32      ## 48 (standard) / 40 (compact)
    controlGap*: float32    ## 8
    fieldGap*: float32      ## 16 (standard) / 12 (compact)
    panelPad*: float32      ## 20 (standard) / 16 (compact)
    pagePad*: float32       ## 24 (standard) / 16 (compact)
    buttonMinW*: float32    ## 64
    inputPrefW*: float32    ## 240
    sliderPrefW*: float32   ## 160
    progressPrefW*: float32 ## 160
    iconSize*: float32      ## 16
    iconSizeSm*: float32    ## 14
    iconSizePage*: float32  ## 20
    fonts*: array[TextRole, TypeSpec]

const
  # Spacing scale (logical px)
  Space2* = 2.0'f32
  Space4* = 4.0'f32
  Space6* = 6.0'f32
  Space8* = 8.0'f32
  Space12* = 12.0'f32
  Space16* = 16.0'f32
  Space20* = 20.0'f32
  Space24* = 24.0'f32
  Space32* = 32.0'f32

  # Fixed desktop radii by component role (crisp 4/5/8/10 scale, never bubbly)
  RadiusCheckbox* = 4.0'f32
  RadiusBadge* = 4.0'f32
  RadiusTooltip* = 5.0'f32
  RadiusControl* = 5.0'f32
  RadiusMenu* = 8.0'f32
  RadiusPanel* = 8.0'f32
  RadiusDialog* = 10.0'f32

  # Focus ring geometry: flush 3px translucent halo (macOS / nsh-ui style)
  FocusRingOffset* = 0.0'f32
  FocusRingWidth* = 3.0'f32
  FocusRingRadiusDelta* = 3.0'f32

  # Control geometry constants
  CheckboxSize* = 16.0'f32
  RadioSize* = 16.0'f32
  RadioDotSize* = 6.0'f32
  SwitchTrackW* = 32.0'f32
  SwitchTrackH* = 18.0'f32
  SwitchKnobSize* = 14.0'f32
  SwitchKnobInset* = 2.0'f32
  SliderTrackH* = 4.0'f32
  SliderKnobSize* = 14.0'f32
  SliderHaloRadius* = 11.0'f32
  ProgressTrackH* = 4.0'f32
  ProgressGap* = 2.0'f32
  ScrollbarTrackW* = 12.0'f32
  ScrollbarThumbW* = 6.0'f32
  ScrollbarThumbHoverW* = 8.0'f32
  ScrollbarMinThumb* = 24.0'f32
  BadgeHeight* = 20.0'f32
  BadgePadX* = 6.0'f32
  IconSizeDefault* = 16.0'f32
  IconSizeSmall* = 14.0'f32
  IconSizePage* = 20.0'f32

proc pillRadius*(height: float32): float32 {.inline.} =
  height * 0.5'f32

proc baseTypeSpec*(role: TextRole): TypeSpec =
  ## Unscaled typography roles from `docs/design-system/README.md`.
  ## Backends supporting only boolean bold map weight >= 600 to `bold = true`.
  case role
  of trTitle:   TypeSpec(size: 20, lineHeight: 28, weight: 600, bold: true)
  of trHeading: TypeSpec(size: 16, lineHeight: 24, weight: 600, bold: true)
  of trBody:    TypeSpec(size: 14, lineHeight: 22, weight: 400, bold: false)
  of trControl: TypeSpec(size: 13, lineHeight: 20, weight: 400, bold: false)
  of trAction:  TypeSpec(size: 13, lineHeight: 20, weight: 500, bold: false)
  of trCaption: TypeSpec(size: 12, lineHeight: 18, weight: 400, bold: false)
  of trMono:    TypeSpec(size: 13, lineHeight: 20, weight: 400, bold: false, mono: true)

proc sanitizeTextScale*(scale: float32): float32 {.inline.} =
  if scale != scale or scale <= 0.5'f32 or scale > 5.0'f32:
    1.0'f32
  else:
    scale

proc computeMetrics*(density: Density = tdStandard,
                     textScale: float32 = 1.0'f32): UiMetrics =
  ## Compute density & text-scale metrics using the spec single-pass formula:
  ##   L = ceil(specLineHeight * s)
  ##   controlH = max(H, L + H - 20, iconH + 8)
  ##   rowH     = max(R, L + R - 20, iconH + 8)
  let s = sanitizeTextScale(textScale)
  let baseH = if density == tdCompact: 28.0'f32 else: 32.0'f32
  let baseP = if density == tdCompact: 8.0'f32 else: 12.0'f32
  let baseR = if density == tdCompact: 30.0'f32 else: 36.0'f32
  let baseToolbar = if density == tdCompact: 40.0'f32 else: 48.0'f32

  result.density = density
  result.textScale = s
  result.iconSize = IconSizeDefault
  result.iconSizeSm = IconSizeSmall
  result.iconSizePage = IconSizePage

  for role in TextRole:
    let base = baseTypeSpec(role)
    let scaledSize = float32(round(float64(base.size) * float64(s) * 2.0) / 2.0)
    let scaledLine = float32(ceil(float64(base.lineHeight) * float64(s)))
    result.fonts[role] = TypeSpec(
      size: scaledSize,
      lineHeight: scaledLine,
      weight: base.weight,
      bold: base.bold,
      mono: base.mono,
    )

  let controlLine = result.fonts[trControl].lineHeight
  result.controlH = max(baseH, max(controlLine + baseH - 20.0'f32,
                                   result.iconSize + 8.0'f32))
  result.controlPadX = baseP
  result.rowH = max(baseR, max(controlLine + baseR - 20.0'f32,
                               result.iconSize + 8.0'f32))
  result.toolbarH = max(baseToolbar, result.controlH + 12.0'f32)
  result.controlGap = Space8
  result.fieldGap = if density == tdCompact: Space12 else: Space16
  result.panelPad = if density == tdCompact: Space16 else: Space20
  result.pagePad = if density == tdCompact: Space16 else: Space24
  result.buttonMinW = 64.0'f32
  result.inputPrefW = 240.0'f32
  result.sliderPrefW = 160.0'f32
  result.progressPrefW = 160.0'f32

proc defaultMetrics*(): UiMetrics {.inline.} =
  computeMetrics(tdStandard, 1.0'f32)
