import 'package:design_system/design_system.dart';
import 'package:kartka/core/ui/section_mark.dart';
import 'package:kartka/library/state/library_controller.dart';
import 'package:kartka/library/state/library_query.dart';
import 'package:material_ui/material_ui.dart';

/// Each sort's glyph and its spoken name.
const Map<LibrarySort, ({IconData icon, String spoken})> _sorts = {
  LibrarySort.title: (icon: Icons.sort_by_alpha, spoken: 'Title'),
  LibrarySort.lastRead: (icon: Icons.history, spoken: 'Last read'),
  LibrarySort.dateAdded: (icon: Icons.event_outlined, spoken: 'Date added'),
  LibrarySort.unread: (icon: Icons.numbers, spoken: 'Unread count'),
};

/// Opens the sort and filter sheet; changes apply live.
Future<void> showLibraryOptions(BuildContext context, LibraryController c) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) =>
          ListenableBuilder(listenable: c, builder: (context, _) => _Sheet(c)),
    );

class _Sheet extends StatelessWidget {
  const new(this.c);

  final LibraryController c;

  @override
  Widget build(BuildContext context) {
    final q = c.query;
    void set(LibraryQuery next) => c.query = next;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionMark(Icons.filter_list, semanticLabel: 'Filter'),
            CheckboxListTile(
              secondary: const Icon(
                Icons.mark_chat_unread_outlined,
                semanticLabel: 'Unread',
              ),
              value: q.unreadOnly,
              onChanged: (v) => set(q.copyWith(unreadOnly: v)),
            ),
            CheckboxListTile(
              secondary: const Icon(
                Icons.download_done,
                semanticLabel: 'Downloaded',
              ),
              value: q.downloadedOnly,
              onChanged: (v) => set(q.copyWith(downloadedOnly: v)),
            ),
            CheckboxListTile(
              secondary: const Icon(Icons.sync_alt, semanticLabel: 'Tracked'),
              value: q.trackedOnly,
              onChanged: (v) => set(q.copyWith(trackedOnly: v)),
            ),
            const SectionMark(Icons.sort, semanticLabel: 'Sort by'),
            // One of them has the tick.
            for (final MapEntry(:key, value: (:icon, :spoken))
                in _sorts.entries)
              CheckboxListTile(
                secondary: Icon(icon, semanticLabel: spoken),
                value: key == q.sort,
                onChanged: (_) => set(q.copyWith(sort: key)),
              ),
            CheckboxListTile(
              secondary: const Icon(
                Icons.arrow_downward,
                semanticLabel: 'Descending',
              ),
              value: !q.ascending,
              onChanged: (v) => set(q.copyWith(ascending: !v!)),
            ),
          ],
        ),
      ),
    );
  }
}
