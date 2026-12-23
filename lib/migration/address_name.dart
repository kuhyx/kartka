/// The name in a manga's address: `/title/<id>-<name>` (MangaFire) or
/// `/manga/<id>/<name>` (AllManga).
final _urlName = RegExp(r'^/(?:title/[^/-]+-|manga/[^/]+/)([^/]+)$');

/// The second of two equal letters at the end. MangaFire's addresses often
/// have one too many there (`lunch-zakee`, 152 of 522 in the library).
final _doubled = RegExp(r'(?<=([a-z]))\1$');

/// The names [mangaUrl] spells, best first; empty when it has none. It is
/// often the series' first name, in romaji, where the title is a translation
/// no other site has ("Height Difference" is at
/// `/title/3pl79-little-yuu-kun-and-big-kana-chan`, bcf6a474).
List<String> addressNames(String mangaUrl) {
  final name = _urlName.firstMatch(mangaUrl)?.group(1)?.replaceAll('-', ' ');
  if (name == null) return const [];
  return {name.replaceFirst(_doubled, ''), name}.toList();
}
