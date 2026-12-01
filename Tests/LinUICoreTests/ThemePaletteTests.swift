import LinUICore
import Testing

/// The app theme in Light and Dark (PAS-3063). Every text color must stay
/// readable on every surface it can be drawn on, including a hovered row and
/// a card, so neither appearance ends up with dark-on-dark or light-on-light
/// text.
struct ThemePaletteTests {
    /// What macOS draws `Color.primary` (labelColor) in: black or white at
    /// 85% opacity. The popover's titles and actor names use it.
    private func systemLabel(_ appearance: ThemeAppearance) -> ThemeColor {
        appearance == .dark ? .white(0.85) : .black(0.85)
    }

    /// Every background text sits on: the opaque surfaces, plus a card and a
    /// hovered row on the list and detail panes.
    private func textBackgrounds(_ palette: ThemePalette) -> [(String, SyntaxColor)] {
        var backgrounds: [(String, SyntaxColor)] = [
            ("window", palette.window),
            ("sidebar", palette.sidebar),
            ("list", palette.list),
            ("detail", palette.detail),
            ("banner", palette.banner),
            ("selection", palette.selection),
        ]
        for (name, surface) in [("list", palette.list), ("detail", palette.detail)] {
            backgrounds.append(("card on \(name)", palette.card.composited(over: surface)))
            backgrounds.append(("hover on \(name)", palette.hover.composited(over: surface)))
            backgrounds.append(("tag on \(name)", palette.tagFill.composited(over: surface)))
        }
        return backgrounds
    }

    @Test(arguments: ThemeAppearance.allCases)
    func textColorsAreReadableOnEveryBackground(appearance: ThemeAppearance) {
        let palette = ThemePalette.palette(for: appearance)
        let label = systemLabel(appearance)
        for (name, background) in textBackgrounds(palette) {
            let texts: [(String, SyntaxColor)] = [
                ("label", label.composited(over: background)),
                ("secondary", palette.secondaryText),
                ("accent", palette.accent),
                ("link", palette.link),
                ("warning", palette.warning),
            ]
            for (role, color) in texts {
                let ratio = color.contrast(with: background)
                #expect(ratio >= 4.5, "\(appearance) \(role) on \(name): \(ratio)")
            }
        }
    }

    @Test(arguments: ThemeAppearance.allCases)
    func indicatorsStandOutFromEveryBackground(appearance: ThemeAppearance) {
        let palette = ThemePalette.palette(for: appearance)
        for (name, background) in textBackgrounds(palette) {
            let unread = palette.unread.contrast(with: background)
            #expect(unread >= 3, "\(appearance) unread dot on \(name): \(unread)")
            for tint in NotificationTint.allCases where name != "selection" {
                let ratio = palette.tint(tint).contrast(with: background)
                #expect(ratio >= 3, "\(appearance) \(tint) icon on \(name): \(ratio)")
            }
        }
    }

    @Test(arguments: ThemeAppearance.allCases)
    func mentionsAndAccentFillsAreReadable(appearance: ThemeAppearance) {
        let palette = ThemePalette.palette(for: appearance)
        let mentionBackground = palette.mentionBackground.composited(over: palette.detail)
        #expect(palette.mention.contrast(with: mentionBackground) >= 4.5)
        let white = SyntaxColor(hex: 0xFFFFFF)
        #expect(white.contrast(with: palette.accentFill) >= 4.5)
    }

    @Test(arguments: ThemeAppearance.allCases)
    func hoverAndTagFillsAreVisible(appearance: ThemeAppearance) {
        let palette = ThemePalette.palette(for: appearance)
        for layer in [palette.hover, palette.tagFill, palette.hairline] {
            let ratio = layer.composited(over: palette.list).contrast(with: palette.list)
            #expect(ratio >= 1.08, "\(appearance) \(layer) on list: \(ratio)")
        }
    }

    /// Translucent layers lighten a dark surface and darken a light one;
    /// white layers on Light would vanish (the old `Color.white.opacity`).
    @Test func layersUseTheOppositeBaseOfTheirSurface() {
        let layers: (ThemePalette) -> [ThemeColor] = { palette in
            [
                palette.hairline,
                palette.card,
                palette.hover,
                palette.tagFill,
                palette.selectedFill,
                palette.codeBackground,
                palette.quoteBar,
                palette.diffFiller,
            ]
        }
        #expect(layers(.light).allSatisfy { $0.rgb.luminance < 0.05 })
        #expect(layers(.dark).allSatisfy { $0.rgb.luminance > 0.9 })
    }

    @Test func surfacesAreDarkOnDarkAndLightOnLight() {
        #expect(ThemePalette.dark.surfaces.allSatisfy { $0.luminance < 0.05 })
        #expect(ThemePalette.light.surfaces.allSatisfy { $0.luminance > 0.85 })
    }

    @Test func theDetailPaneMatchesTheDiffBackground() {
        #expect(ThemePalette.dark.detail == HighlightPalette.dark.background)
        #expect(ThemePalette.light.detail == HighlightPalette.light.background)
    }

    @Test func compositingBlendsTowardTheBackground() {
        let gray = ThemeColor.white(0.5).composited(over: SyntaxColor(hex: 0x000000))
        #expect(abs(gray.red - 0.5) < 0.0001)
        #expect(ThemeColor.black(1)
            .composited(over: SyntaxColor(hex: 0xFFFFFF)) == SyntaxColor(hex: 0x000000))
        #expect(ThemeColor.black(0)
            .composited(over: SyntaxColor(hex: 0xFFFFFF)) == SyntaxColor(hex: 0xFFFFFF))
    }
}
