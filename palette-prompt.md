# 世界时钟配色提示词

用法：把截图 /Users/jinhao/Projects/desktop-world-clock/.backup/v13-crescent-live.png 一起贴进去。
ChatGPT 用 A 版，Gemini 用 B 版：两版风格方向不同，10 张不会撞。

---

## A 版（ChatGPT）

The attached image is a macOS desktop world-clock widget I built. I like the layout but the colors are ugly. Use your image generation tool to create **5 separate images**, each one the same widget recolored in a **completely different style**.

Keep everything except color exactly as it is:
- Same layout: one dark rounded outer frame holding 5 tall rounded tiles side by side, same proportions, same corner radii, same spacing.
- Same text, same positions, same sizes, same bold system sans-serif font (SF Pro). Copy the text exactly: New York 04:00, London 09:00, Dubai 13:00, Beijing 17:00, Sydney 20:00; the two temperature lines in each tile (H:10° L:1° / H:50° L:34° etc.); "Today" at the bottom.
- Same icons: a sun on daytime tiles (London, Dubai, Beijing), a crescent moon on nighttime tiles (New York, Sydney).
- No new elements: no labels, decorations, textures, patterns, glow effects, extra icons, or watermarks.

What to change: outer frame color, daytime tile color, nighttime tile color, text colors (city name, time, °C line, °F line, "Today"), and sun/moon icon colors. A subtle top-to-bottom gradient inside a tile is fine.

Rules for every palette:
- You can tell day from night at a glance from across the room.
- All text clearly readable (WCAG contrast at least 4.5:1). The time is the most prominent element; the °F line is quieter than the °C line.
- It must look good sitting on a typical macOS wallpaper.
- Show the widget straight-on, flat, centered on a plain neutral background, wide landscape format. No perspective, no mockup device, no hands.

The 5 styles (one per image, make them truly different from each other):
1. Nordic minimal: muted, almost monochrome, soft grey-blue and oat tones.
2. Japanese print: washi paper cream for day, indigo ink for night, a touch of vermilion.
3. Sunrise and dusk: warm peach/coral day tiles, deep violet-plum night tiles.
4. Retro e-ink / Kindle: paper grey, near-black text, high contrast, no saturation.
5. Forest: sage and moss green day tiles, deep pine night tiles, warm brass icons.

After each image, write the palette as hex codes in this format so I can code it:
`Name | frame #xxxxxx | day tile top #xxxxxx bottom #xxxxxx | night tile top #xxxxxx bottom #xxxxxx | day text #xxxxxx | night text #xxxxxx | °F line day #xxxxxx night #xxxxxx | sun #xxxxxx | moon #xxxxxx`

---

## B 版（Gemini）

（前面和 A 版一模一样，从 "The attached image is…" 一直到 "No perspective, no mockup device, no hands."，只把 5 种风格换成下面这组：）

The 5 styles (one per image, make them truly different from each other):
1. Apple-like clean: pure light grey day tiles, graphite night tiles, iOS system-blue accents only on the icons.
2. Mediterranean: sun-bleached white-blue day tiles, deep Aegean navy night tiles, lemon-yellow sun.
3. Neon night city: dark charcoal frame, electric cyan and magenta accents, but text still calm and readable.
4. Desert terracotta: sand and clay day tiles, burnt-umber night tiles, cream text.
5. Pastel candy: soft mint and lavender day tiles, dusty periwinkle night tiles, gentle and low saturation.

After each image, write the palette as hex codes in this format so I can code it:
`Name | frame #xxxxxx | day tile top #xxxxxx bottom #xxxxxx | night tile top #xxxxxx bottom #xxxxxx | day text #xxxxxx | night text #xxxxxx | °F line day #xxxxxx night #xxxxxx | sun #xxxxxx | moon #xxxxxx`
