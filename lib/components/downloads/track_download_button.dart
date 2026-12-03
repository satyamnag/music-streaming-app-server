/// The per-track download control: one icon, four honest states.
///
///   * not downloaded - a download glyph; tapping starts the transfer
///   * downloading    - a determinate ring showing real progress; tapping cancels
///   * downloaded     - a tick; tapping offers to remove it
///   * failed         - the download glyph again, with the reason as a tooltip
///
/// It observes [DownloadsStore] and [DownloadsService] directly, so the same
/// button in several places (a card, the Library, a list) always agrees without
/// any provider plumbing, and a change in one place repaints them all.
library;

import 'dart:io';

import 'package:flutter/material.dart';

import 'package:sangeet/models/metadata/metadata.dart';
import 'package:sangeet/services/downloads/downloads_service.dart';
import 'package:sangeet/services/downloads/downloads_store.dart';

/// What tapping the button is currently able to do for [track].
enum DownloadButtonState { idle, downloading, downloaded }

class TrackDownloadButton extends StatefulWidget {
  final SangeetTrackObject track;

  /// Diameter of the tap target. Cards use a small value; the Library a larger.
  final double size;

  /// Size of the glyph inside the shell.
  ///
  /// Supplied by the full-screen player so this control's icon matches the
  /// transport icons beside it exactly; defaults to 60% of [size], which is the
  /// proportion the cards were designed around.
  final double? iconSize;

  /// Optional contrast shell, for use over artwork.
  final bool onArtwork;

  const TrackDownloadButton({
    super.key,
    required this.track,
    this.size = 28,
    this.iconSize,
    this.onArtwork = true,
  });

  @override
  State<TrackDownloadButton> createState() => _TrackDownloadButtonState();
}

class _TrackDownloadButtonState extends State<TrackDownloadButton> {
  bool _busy = false;

  String get _trackId => widget.track.id;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        DownloadsStore.instance,
        DownloadsService.instance.progress,
        DownloadsService.instance.failures,
      ]),
      builder: (context, _) {
        final downloaded = DownloadsStore.instance.isDownloaded(_trackId);
        final progress = DownloadsService.instance.progressFor(_trackId);
        final downloading =
            progress != null || DownloadsService.instance.isDownloading(_trackId);
        final failure = DownloadsService.instance.failureFor(_trackId);

        final state = downloaded
            ? DownloadButtonState.downloaded
            : downloading
                ? DownloadButtonState.downloading
                : DownloadButtonState.idle;

        return Semantics(
          button: true,
          label: switch (state) {
            DownloadButtonState.downloaded => 'Remove download',
            DownloadButtonState.downloading => 'Stop download',
            DownloadButtonState.idle => 'Download for offline',
          },
          child: Tooltip(
            message: switch (state) {
              DownloadButtonState.downloaded => 'Downloaded - tap to remove',
              DownloadButtonState.downloading =>
                'Downloading ${((progress?.fraction ?? 0) * 100).round()}% - tap to stop',
              DownloadButtonState.idle => failure == null
                  ? 'Download for offline listening'
                  : _failureMessage(failure),
            },
            child: Material(
              color: widget.onArtwork
                  ? Colors.black.withValues(alpha: 0.55)
                  : Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _busy ? null : () => _onTap(state),
                child: SizedBox(
                  width: widget.size,
                  height: widget.size,
                  child: Center(child: _glyph(context, state, progress)),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _glyph(
    BuildContext context,
    DownloadButtonState state,
    DownloadProgress? progress,
  ) {
    final iconSize = widget.iconSize ?? widget.size * 0.6;
    final color = widget.onArtwork
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    switch (state) {
      case DownloadButtonState.downloaded:
        return Icon(Icons.download_done_rounded, size: iconSize, color: color);
      case DownloadButtonState.downloading:
        final fraction = progress?.fraction ?? 0;
        return SizedBox(
          width: iconSize,
          height: iconSize,
          child: CircularProgressIndicator(
            value: fraction <= 0 ? null : fraction,
            strokeWidth: 2.2,
            color: color,
            backgroundColor: color.withValues(alpha: 0.25),
          ),
        );
      case DownloadButtonState.idle:
        return Icon(Icons.download_rounded, size: iconSize, color: color);
    }
  }

  Future<void> _onTap(DownloadButtonState state) async {
    if (state == DownloadButtonState.downloading) {
      DownloadsService.instance.cancel(_trackId);
      return;
    }
    if (state == DownloadButtonState.downloaded) {
      final remove = await _confirmRemove();
      if (!remove) return;
      _setBusy(true);
      try {
        await DownloadsService.instance.remove(_trackId);
      } finally {
        _setBusy(false);
      }
      return;
    }

    _setBusy(true);
    try {
      final failure = await DownloadsService.instance.download(widget.track);
      if (!mounted || failure == null) return;
      if (failure == DownloadFailure.alreadyDownloaded) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(_failureMessage(failure))),
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> _confirmRemove() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove download?'),
        content: Text(
          '\u201c${widget.track.name}\u201d will be deleted from this device. '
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
    return result ?? false;
  }

  void _setBusy(bool value) {
    if (!mounted) return;
    setState(() => _busy = value);
  }

  String _failureMessage(DownloadFailure failure) => switch (failure) {
        DownloadFailure.notAllowed =>
          'This track needs an active subscription to download.',
        DownloadFailure.network => 'Could not reach the server. Try again.',
        DownloadFailure.write => 'The download could not be saved. Try again.',
        DownloadFailure.cancelled => 'Download stopped.',
        DownloadFailure.alreadyDownloaded => 'Already downloaded.',
      };
}

/// Convenience for a list row: cover from the device when it exists.
Widget downloadedCover({
  required String? coverPath,
  required double size,
  required String fallbackLabel,
}) {
  final path = (coverPath ?? '').trim();
  if (path.isNotEmpty && File(path).existsSync()) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.file(
        File(path),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => _coverFallback(size),
      ),
    );
  }
  return _coverFallback(size);
}

Widget _coverFallback(double size) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Icon(Icons.music_note_rounded, size: size * 0.5),
    );
