import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:myapp/plus/plus.dart';
import 'package:myapp/services/server.dart';
import 'package:myapp/widgets/form_controls.dart';
import 'package:myapp/widgets/orbit.dart';
import 'package:url_launcher/url_launcher.dart';

typedef SavedLink = ({String label, String url});

/// Up to three links under someone's bio.
class LinksPage extends StatefulWidget {
  const LinksPage({super.key, this.load = _load, this.save = Server.saveLinks});

  final Future<List<SavedLink>> Function() load;
  final Future<void> Function(List<SavedLink> links) save;

  /// Also those that are hidden for now.
  static Future<List<SavedLink>> _load() async {
    final me = FirebaseAuth.instance.currentUser!.uid;
    final user = (await FirebaseFirestore.instance.collection('users').doc(me).get()).data();
    return [
      if (user?['links'] case final List<Object?> links)
        for (final link in links.whereType<Map<Object?, Object?>>())
          (label: '${link['label'] ?? ''}', url: '${link['url'] ?? ''}'),
    ];
  }

  @override
  State<LinksPage> createState() => _LinksPageState();
}

class _LinksPageState extends State<LinksPage> {
  static const _most = 3;
  final _labels = [for (var i = 0; i < _most; i++) TextEditingController()];
  final _urls = [for (var i = 0; i < _most; i++) TextEditingController()];
  bool _loaded = false;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final links = await widget.load();
      if (!mounted) return;
      for (final (i, link) in links.take(_most).indexed) {
        _labels[i].text = link.label;
        _urls[i].text = link.url;
      }
      setState(() {
        _loaded = true;
        _error = null;
      });
    } catch (e) {
      debugPrint('Could not load links: $e');
      if (mounted) setState(() => _error = 'Your links could not be loaded. Please try again.');
    }
  }

  @override
  void dispose() {
    for (final field in [..._labels, ..._urls]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.save([
        for (var i = 0; i < _most; i++)
          if (_urls[i].text.trim().isNotEmpty)
            (label: _labels[i].text.trim(), url: _urls[i].text.trim()),
      ]);
      if (!mounted) return;
      Navigator.of(context).pop();
      messenger.showSnackBar(const SnackBar(content: Text('Your links are saved.')));
    } catch (e) {
      debugPrint('Could not save links: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ServerException ? e.message : 'That did not work. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Links')),
      body: !_loaded && _error == null
          ? const Center(child: OrbitLoader(size: 44))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                if (_loaded) ...[
                  Text(
                    'They show under your bio while you have MarzNet Plus. Everyone sees where each '
                    'one leads.',
                    style: TextStyle(fontSize: 15, height: 1.45, color: scheme.onSurfaceVariant),
                  ),
                  for (var i = 0; i < _most; i++) ...[
                    const SizedBox(height: 20),
                    WordsField(
                      label: 'Link ${i + 1}',
                      controller: _urls[i],
                      limit: 300,
                      keyboardType: TextInputType.url,
                    ),
                    const SizedBox(height: 10),
                    WordsField(label: 'Its name, if you like', controller: _labels[i], limit: 40),
                  ],
                ],
                if (_error case final error?)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(error, style: TextStyle(fontSize: 15, color: scheme.error)),
                    ),
                  ),
                const SizedBox(height: 20),
                if (_loaded)
                  PrimaryButton(label: 'Save', busy: _busy, onPressed: _save)
                else
                  TextButton(onPressed: _start, child: const Text('Try again')),
              ],
            ),
    );
  }
}

/// The links on a profile. Each says where it leads before it is tapped.
class BioLinks extends StatelessWidget {
  const BioLinks({super.key, required this.links, this.open});

  final List<BioLink> links;
  final Future<void> Function(Uri url)? open;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (:label, :url) in links)
          Semantics(
            link: true,
            label: label.isEmpty ? url.host : '$label, ${url.host}',
            excludeSemantics: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => (open ?? _launch)(url),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.link, size: 18, color: scheme.primary),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          text: label.isEmpty ? url.host : label,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                          children: [
                            if (label.isNotEmpty)
                              TextSpan(
                                text: '  ${url.host}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w400,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  static Future<void> _launch(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);
}
