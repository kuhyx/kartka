/// A series as a metadata service knows it: every name, the people who
/// made it, its synopsis and its cover's url.
typedef TitleInfo = ({
  String title,
  List<String> altTitles,
  List<String> authors,
  String? description,
  String? coverUrl,
});

/// Finds a series by one of its names in a metadata service (MangaDex, the
/// first in the registry as it knows the most names; then MangaUpdates),
/// for a library entry known by its title alone: its source is gone, so
/// its other names (an English title for a romaji one) come from here.
abstract interface class TitleLookup {
  /// The series [title] may name, best first; empty when none. Throws on
  /// a failed request.
  Future<List<TitleInfo>> lookup(String title);
}
