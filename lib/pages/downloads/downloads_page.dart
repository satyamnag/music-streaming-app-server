/// Library → Downloaded songs.
///
/// WHY IT IS A `MaterialPageRoute`, NOT A ROUTE PAGE
/// -------------------------------------------------
/// The app's screens are `auto_route` pages, and adding one means regenerating
/// `routes.gr.dart` with `build_runner`. This screen must ship without touching
/// generated code, so it is pushed directly. That keeps the feature additive:
/// if it were ever removed, nothing else in the route graph would change.
///
/// WHAT IT SHOWS
///   Only what is actually on the device - cover, title, length and size - and it
///   plays from the local file with the network down, because the track object is
///   rebuilt from the snapshot saved with the download.
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/provider/audio_player/audio_player.dart';
import 'package:sangeet/components/downloads/track_download_button.dart';
import 'package:sangeet/services/downloads/downloaded_track.dart';
import 'package:sangeet/services/downloads/downloads_service.dart';
import 'package:sangeet/services/downloads/downloads_store.dart';

/// Opens the downloaded songs screen.
Future<void> openDownloadsPage(BuildContext context) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => const DownloadsPage()),
  );
}

class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Downloaded songs'),
        actions: [
          AnimatedBuilder(
            animation: DownloadsStore.instance,
            builder: (context, _) {
              final bytes = DownloadsStore.instance.totalBytes;
              if (bytes <= 0) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Text(
                    _formatBytes(bytes),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: Listenable.merge([
          DownloadsStore.instance,
          DownloadsService.instance.progress,
        ]),
        builder: (context, _) {
          final rows = DownloadsStore.instance.all;
          if (rows.isEmpty) {
            return const _EmptyDownloads();
          }
          return ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final row = rows[index];
              final downloading =
                  DownloadsService.instance.isDownloading(row.trackId);
              return ListTile(
                leading: downloadedCover(
                  coverPath: row.coverPath,
                  size: 48,
                  fallbackLabel: row.title,
                ),
                title: Text(
                  row.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${_formatDuration(row.durationMs)} · '
                  '${_formatBytes(row.bytes)}'
                  '${downloading ? ' · downloading…' : ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _play(context, ref, row),
                trailing: IconButton(
                  tooltip: 'Remove download',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => _remove(context, row),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    DownloadedTrack row,
  ) async {
    // NO SIGN-IN GATE HERE (owner report, 2026-12-11).
    //
    // This used to call `PremiumAccess.requireSignInToPlay`, whose "the session is
    // still resolving" branch waits on Clerk and then opens the sign-in sheet. A
    // listener who is OFFLINE and signed out can satisfy neither: Clerk cannot
    // refresh without a network, and the sign-in sheet cannot complete either. The
    // result was the spinner that span forever on the Downloads screen - the track
    // was already on the device and could have played immediately.
    //
    // A downloaded track is already local and was entitled when it was downloaded,
    // so it needs no network check at play time. This is the rule the owner asked
    // for: "completely offline users can listen to the downloaded tracks even when
    // they are not logged in".
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final json = row.trackJson;
      final track = SangeetFullTrackObject.fromJson(json);
      await ref.read(audioPlayerProvider.notifier).jumpToTrack(track);
    } catch (error) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text(
            'This download can not be opened. Remove it and download again.',
          ),
        ),
      );
    }
  }

  Future<void> _remove(BuildContext context, DownloadedTrack row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove download?'),
        content: Text(
          '\u201c${row.title}\u201d will be deleted from this device. '
          'It stays available to stream.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await DownloadsService.instance.remove(row.trackId);
  }
}

/// The single entry point in the Library screen: count, size, and a tap target.
class DownloadsLibraryTile extends StatelessWidget {
  const DownloadsLibraryTile({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: DownloadsStore.instance,
      builder: (context, _) {
        final count = DownloadsStore.instance.length;
        final bytes = DownloadsStore.instance.totalBytes;
        return Card(
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.download_done_rounded),
            title: const Text('Downloaded songs'),
            subtitle: Text(
              count == 0
                  ? 'Save a song with the download icon to listen offline'
                  : '$count song${count == 1 ? '' : 's'} · ${_formatBytes(bytes)} available offline',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => openDownloadsPage(context),
          ),
        );
      },
    );
  }
}

class _EmptyDownloads extends StatelessWidget {
  const _EmptyDownloads();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.download_for_offline_outlined, size: 56),
            const SizedBox(height: 16),
            Text(
              'Nothing downloaded yet',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              'Tap the download icon on any song to keep it on this device '
              'and listen without a connection.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

String _formatDuration(int durationMs) {
  if (durationMs <= 0) return '--:--';
  final total = Duration(milliseconds: durationMs);
  final minutes = total.inMinutes;
  final seconds = total.inSeconds.remainder(60);
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

String _formatBytes(int bytes) {
  if (bytes <= 0) return '0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb < 1) return '${(bytes / 1024).round()} KB';
  if (mb < 100) return '${mb.toStringAsFixed(1)} MB';
  return '${mb.round()} MB';
}
