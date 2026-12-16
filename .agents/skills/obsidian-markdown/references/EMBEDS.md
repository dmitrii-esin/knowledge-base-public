# Embeds Reference

## Vault overlay (this knowledge base)

Generic Obsidian embed examples below are **not** all allowed in `/wiki/`. Follow `AGENTS.md`, `.agents/ARCHITECTURE.md` ("Assets"), and `.agents/skills/wiki-image`:

- **No external image hotlinks (`![...](https://...)`):** `.githooks/pre-commit` (`SELF-EXT-IMG`) blocks external image URLs. Store curated images in `wiki/assets/` (or provenance images in `sources/media/`, <= 2 MiB) and embed locally with descriptive alt text (`![Descriptive alt text](../assets/YYYY-MMDD-slug.png)`).
- **No audio or video embeds (`![[audio.mp3]]`) in git:** `.githooks/pre-commit` (`INV-ASSET-TYPE`) blocks audio/video binaries in the vault.
- **No bare `![[image.png]]` without caption/alt text:** `/wiki-lint` (`MISSING-ALT`) flags bare wiki-embeds unless an adjacent caption carries the full description.

Use the generic Obsidian examples below only when working outside this vault's pre-commit gates.

---

## Embed Notes

```markdown
![[Note Name]]
![[Note Name#Heading]]
![[Note Name#^block-id]]
```

## Embed Images

```markdown
![[image.png]]
![[image.png|640x480]]    Width x Height
![[image.png|300]]        Width only (maintains aspect ratio)
```

## External Images

```markdown
![Alt text](https://example.com/image.png)
![Alt text|300](https://example.com/image.png)
```

## Embed Audio

```markdown
![[audio.mp3]]
![[audio.ogg]]
```

## Embed PDF

```markdown
![[document.pdf]]
![[document.pdf#page=3]]
![[document.pdf#height=400]]
```

## Embed Bases

```markdown
![[BaseFile.base]]
![[BaseFile.base#View Name]]
```

## Embed Lists

```markdown
![[Note#^list-id]]
```

Where the list has a block ID:

```markdown
- Item 1
- Item 2
- Item 3

^list-id
```

## Embed Search Results

````markdown
```query
tag:#project status:done
```
````
