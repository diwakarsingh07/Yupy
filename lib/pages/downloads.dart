import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../data.dart';
import '../l10n/l10n.dart';
import '../menus.dart';
import '../state.dart';
import '../system.dart';
import '../theme.dart';
import '../ui.dart';
import 'common.dart';

/// Height of the title bar row; content starts below it.
const _headerH = 140.0;

/// Saved songs: play them offline, see their size and lyrics, or delete them.
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});

  void _openFolder(BuildContext context) {
    final dir = context.appRead.downloads.dir;
    Directory(dir).createSync(recursive: true);
    openExternal(dir);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final entries = app.downloads.entries;
    final tracks = [for (final e in entries) Track.of(e.track)];
    final bytes = app.downloads.totalBytes;
    return Stack(
      children: [
        Positioned(
          left: 40,
          right: 40,
          top: 72,
          child: Row(
            children: [
              // Fixed line height so titles don't jump between languages
              Flexible(
                child: CjkText(
                  l.navDownloads,
                  maxLines: 1,
                  softWrap: false,
                  style: ts(44, w: w800, f: F.wide),
                  strutStyle: const StrutStyle(
                    fontFamily: 'ArchivoWide',
                    fontSize: 44,
                    forceStrutHeight: true,
                  ),
                ),
              ),
              const Spacer(),
              IconBtn(
                'folder',
                size: BtnSize.m,
                tip: l.actionOpen,
                onTap: () => _openFolder(context),
              ),
            ],
          ),
        ),
        Positioned(
          left: 32,
          right: 0,
          top: _headerH,
          bottom: 0,
          child: entries.isEmpty
              ? Center(
                  child: EmptyMessage(
                    title: l.downloadsEmptyTitle,
                    sub: l.downloadsEmptyHint,
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 48, 0),
                      child: SizedBox(
                        height: 40,
                        child: Row(
                          children: [
                            PlayPill(
                              height: 40,
                              onTap: () => app.playList(
                                tracks,
                                from: 'downloads',
                                name: l.navDownloads,
                                shuffled: false,
                              ),
                            ),
                            const SizedBox(width: 8),
                            SoftPill(
                              label: l.actionShuffle,
                              icon: 'shuffle',
                              onTap: () => app.playList(
                                tracks,
                                from: 'downloads',
                                name: l.navDownloads,
                                shuffled: true,
                              ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: tx(
                                '${l.countTracks(entries.length)} · '
                                '${formatBytes(bytes, Localizations.localeOf(context))}',
                                13,
                                w: w600,
                                c: P.faint,
                              ),
                            ),
                            SoftPill(
                              label: l.storageClearDownloads,
                              icon: 'trash',
                              height: 36,
                              onTap: () => app.clearDownloads(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: ScrollEdgeFade(
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(8, 0, 48, 200),
                          itemCount: entries.length,
                          itemExtent: 60,
                          itemBuilder: (_, i) {
                            final e = entries[i];
                            final t = tracks[i];
                            return FadeIn(
                              delay: math.min(i, 12) * 25,
                              child: _DownloadRow(
                                entryKey: e.key,
                                track: t,
                                size: e.bytes,
                                hasLyrics: e.hasLyrics,
                                index: i,
                                tracks: tracks,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _DownloadRow extends StatelessWidget {
  const _DownloadRow({
    required this.entryKey,
    required this.track,
    required this.size,
    required this.hasLyrics,
    required this.index,
    required this.tracks,
  });

  final String entryKey;
  final Track track;
  final int size;
  final bool hasLyrics;
  final int index;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final app = context.app;
    final l = context.l10n;
    final playing = app.track.key == track.key;
    void play() => playing
        ? app.togglePlay()
        : app.playList(
            tracks,
            start: index,
            from: 'downloads',
            name: l.navDownloads,
          );
    return Tap(
      key: ValueKey('download-row-$entryKey'),
      onDoubleTap: play,
      onMenu: (p) => showMenu(context, p, trackMenu(context, track)),
      builder: (_, h, _) => AnimatedContainer(
        duration: fast,
        height: 56,
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: squircle(
          12,
          color: playing
              ? (P.dark ? wa(0.08) : ba(0.05))
              : (h ? (P.dark ? wa(0.05) : ba(0.03)) : const Color(0x00000000)),
        ),
        child: Row(
          children: [
            RowIndex(
              n: index + 1,
              hover: h,
              current: playing,
              playing: app.playing,
              width: 36,
              align: Alignment.center,
              onTap: play,
            ),
            const SizedBox(width: 6),
            Cover(track.cover, w: 40, h: 40, r: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  tx(
                    track.title,
                    15,
                    w: w700,
                    f: F.semi,
                    c: playing ? accent : P.ink,
                    lines: 1,
                  ),
                  const SizedBox(height: 3),
                  tx(track.artist, 13, w: w500, c: P.muted, lines: 1),
                ],
              ),
            ),
            if (hasLyrics) ...[
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: squircle(8, color: P.raised),
                child: tx(l.downloadsLyrics, 11, w: w600, c: P.muted),
              ),
            ],
            const SizedBox(width: 16),
            tx(
              formatBytes(size, Localizations.localeOf(context)),
              13,
              w: w500,
              c: P.faint,
              tnum: true,
            ),
            const SizedBox(width: 16),
            SizedBox(
              width: 44,
              child: tx(track.dur, 13, w: w500, c: P.faint, tnum: true),
            ),
            IconBtn(
              'trash',
              key: ValueKey('download-remove-$entryKey'),
              size: BtnSize.s,
              tip: l.menuRemoveDownload,
              onTap: () => app.removeDownload(track),
            ),
          ],
        ),
      ),
    );
  }
}
