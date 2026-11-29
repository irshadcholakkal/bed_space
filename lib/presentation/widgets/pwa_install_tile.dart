import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../data/services/pwa_install.dart';
import '../theme/app_theme.dart';

class PwaInstallTile extends StatefulWidget {
  const PwaInstallTile({super.key});
  @override
  State<PwaInstallTile> createState() => _PwaInstallTileState();
}

class _PwaInstallTileState extends State<PwaInstallTile> {
  bool _busy = false;
  bool _installed = isPwaInstalled();
  Future<void> _installApp() async {
    if (_busy || _installed) return;
    setState(() => _busy = true);
    final result = await installPwa();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _installed =
          result == 'installed' || result == 'accepted' || isPwaInstalled();
    });
    if (result == 'manual_ios' ||
        result == 'manual_browser' ||
        result == 'unavailable') {
      await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
                title: const Text('Install Bedspace'),
                content: Text(result == 'manual_ios'
                    ? 'Open this app in Safari, tap Share, then Add to Home Screen and Add.'
                    : 'Open your browser menu and choose Install app or Add to Home Screen. On desktop, look for the install icon in the address bar. If these options are missing, use a supported browser such as Chrome, Edge, or Safari.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Got it'))
                ],
              ));
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(CupertinoIcons.arrow_down_circle),
        title: Text(_installed ? 'App installed' : 'Install app'),
        subtitle: Text(_installed
            ? 'Open Bedspace from your home screen.'
            : 'Add Bedspace to your home screen.'),
        trailing: _busy
            ? const SizedBox.square(
                dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : _installed
                ? const Icon(CupertinoIcons.checkmark_circle,
                    size: 18, color: AppTheme.successColor)
                : null,
        onTap: _installed || _busy ? null : _installApp,
      );
}
