import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/repositories/sheet_repository.dart';
import '../../data/services/app_update.dart';
import '../../data/services/saas_service.dart';
import '../blocs/auth/auth_bloc.dart';
import '../theme/app_theme.dart';
import '../widgets/membership_tile.dart';
import '../widgets/pwa_install_tile.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/push_notifications.dart';
import '../widgets/workspace_backup_tile.dart';
import '../widgets/workspace_data_tile.dart';
import 'employees_screen.dart';
import '../widgets/app_update_gate.dart';
import '../../data/services/app_currency.dart';

/// Account, workspace, team and app settings.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const _line = Color(0xFFEBEBEB);
  static const _muted = AppTheme.secondaryTextColor;
  bool _syncing = false;

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _sync() async {
    setState(() => _syncing = true);
    // refreshWorkspace reports its own failure message.
    final ok = await refreshWorkspace(context);
    if (!mounted) return;
    setState(() => _syncing = false);
    if (ok) _say('Up to date with Google Sheets.');
  }

  Future<void> _openSheet(String sheetId) async {
    final opened = await openGoogleSheet(sheetId);
    if (!opened && mounted) _say('Could not open Google Sheets.');
  }

  Future<void> _chooseCurrency() async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _CurrencyPicker(),
    );
    if (chosen == null || chosen == AppCurrency.code || !mounted) return;
    try {
      await AppCurrency.save(chosen);
      // Redraw every open screen so amounts show the new currency at once.
      WidgetsBinding.instance.reassembleApplication();
      if (mounted) {
        _say('Currency changed to ${AppCurrency.option(chosen).name}. '
            'Amounts are not converted.');
      }
    } catch (error) {
      if (mounted) {
        _say(error is StateError
            ? error.message
            : 'Could not change the currency. Check your connection.');
      }
    }
  }

  Future<void> _checkForUpdate() async {
    final status = AppUpdate.status.value;
    if (status.busy) return;
    if (status.state == UpdateState.available) {
      await AppUpdate.apply();
      return;
    }
    final result = await AppUpdate.check();
    if (!mounted) return;
    switch (result) {
      case UpdateCheck.available:
        _say('A new version is ready. Tap Update to install it.');
      case UpdateCheck.latest:
        _say('You are on the latest version.');
      case UpdateCheck.offline:
        _say('You are offline. Connect to the internet to check for updates.');
      case UpdateCheck.unavailable:
        _say('Updates are installed automatically in this browser.');
      case UpdateCheck.failed:
        _say(
            'Could not check for updates. Check your connection and try again.');
    }
  }

  Future<bool> _confirm(
      {required String title,
      required String message,
      required String action,
      bool destructive = false}) async {
    final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: Text(title),
              content: Text(message),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Cancel')),
                FilledButton(
                    style: destructive
                        ? FilledButton.styleFrom(
                            backgroundColor: AppTheme.errorColor)
                        : null,
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(action)),
              ],
            ));
    return accepted == true;
  }

  Future<void> _signOut() async {
    if (await _confirm(
            title: 'Sign out?',
            message: 'Your workspace stays saved in Google Sheets.',
            action: 'Sign out') &&
        mounted) {
      context.read<AuthBloc>().add(const AuthSignOutRequested());
    }
  }

  /// Legacy mode only: the spreadsheet is remembered on this device, so
  /// forgetting it lets the owner pick or create another one.
  Future<void> _switchSpreadsheet() async {
    if (!await _confirm(
            title: 'Use a different spreadsheet?',
            message:
                'This device will forget the current spreadsheet and ask you '
                'to choose or create one. Nothing in Google Sheets is deleted.',
            action: 'Choose spreadsheet',
            destructive: true) ||
        !mounted) {
      return;
    }
    final auth = context.read<AuthBloc>();
    await SheetRepository().clearSheetId();
    auth.add(const AuthCheckRequested());
  }

  /// A titled group of rows in one rounded card, separated by hairlines.
  Widget _section(String? title, List<Widget> visible) {
    if (visible.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(title,
                style: const TextStyle(
                    color: _muted, fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: _line)),
          clipBehavior: Clip.antiAlias,
          child: ListTileTheme(
            data: const ListTileThemeData(
                iconColor: AppTheme.textColor,
                contentPadding: EdgeInsets.symmetric(horizontal: 16)),
            child: Column(children: [
              for (var i = 0; i < visible.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 56, color: _line),
                visible[i],
              ],
            ]),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F7),
      appBar: AppBar(
          title: const Text('Settings'),
          backgroundColor: const Color(0xFFF7F7F7)),
      body: BlocBuilder<AuthBloc, AuthState>(builder: (context, auth) {
        final email = switch (auth) {
          AuthAuthenticated(:final userEmail) => userEmail,
          AuthAuthenticatedWithoutSheet(:final userEmail) => userEmail,
          _ => null,
        };
        if (email == null) return const SizedBox.shrink();
        final sheetId = auth is AuthAuthenticated ? auth.sheetId : null;
        final saas = SaasService.configured;
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                Row(children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor:
                        AppTheme.primaryColor.withValues(alpha: .1),
                    child: Text(email.isEmpty ? '?' : email[0].toUpperCase(),
                        style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryColor)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(email,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textColor)),
                          const Text('Signed in',
                              style: TextStyle(color: _muted, fontSize: 13)),
                        ]),
                  ),
                ]),
                if (saas) _section('Membership', const [MembershipTiles()]),
                if (saas)
                  _section('Notifications', const [PushNotificationSettings()]),
                if (sheetId != null)
                  _section('Workspace', [
                    ValueListenableBuilder<String>(
                      valueListenable: AppCurrency.listenable,
                      builder: (context, code, _) {
                        final option = AppCurrency.option(code);
                        return ListTile(
                          leading:
                              const Icon(CupertinoIcons.money_dollar_circle),
                          title: const Text('Currency'),
                          subtitle: Text(
                              'Rent, payments, receipts and reports in ${option.name}'),
                          trailing:
                              Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(code,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primaryColor)),
                            const SizedBox(width: 4),
                            const Icon(CupertinoIcons.chevron_right, size: 16),
                          ]),
                          onTap: _chooseCurrency,
                        );
                      },
                    ),
                    ListTile(
                      leading: const Icon(CupertinoIcons.table),
                      title: const Text('Google Sheet'),
                      subtitle: const Text('Open in Google Sheets'),
                      onTap: () => _openSheet(sheetId),
                      trailing: IconButton(
                        tooltip: 'Copy sheet ID',
                        icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: sheetId));
                          if (mounted) _say('Sheet ID copied.');
                        },
                      ),
                    ),
                    ListTile(
                      leading: const Icon(CupertinoIcons.arrow_2_circlepath),
                      title: const Text('Sync now'),
                      subtitle: const Text('Send saved changes and refresh'),
                      trailing: _syncing
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : null,
                      onTap: _syncing ? null : _sync,
                    ),
                    if (saas) const WorkspaceBackupTile(),
                    if (saas) WorkspaceDataTile(sheetId: sheetId),
                  ]),
                if (sheetId != null)
                  _section('Reports', [
                    ListTile(
                      leading: const Icon(CupertinoIcons.chart_bar_square),
                      title: const Text('Generate a report'),
                      subtitle: const Text(
                          'Rent, payments and expenses for any month, year or dates'),
                      trailing:
                          const Icon(CupertinoIcons.chevron_right, size: 16),
                      onTap: () => context.push('/reports'),
                    ),
                  ]),
                if (saas)
                  _section('Team', [
                    if (sheetId != null)
                      ListTile(
                        leading: const Icon(Icons.groups_outlined),
                        title: const Text('Employees'),
                        subtitle: const Text('Invite people and set access'),
                        trailing:
                            const Icon(CupertinoIcons.chevron_right, size: 16),
                        onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const EmployeesScreen())),
                      ),
                    ListTile(
                      leading: const Icon(Icons.work_outline),
                      title: const Text('Workspaces I work in'),
                      subtitle: const Text('Owners who invited you'),
                      trailing:
                          const Icon(CupertinoIcons.chevron_right, size: 16),
                      onTap: () => context.push('/employee-workspaces'),
                    ),
                  ]),
                if (kIsWeb)
                  _section('App', [
                    const PwaInstallTile(),
                    ValueListenableBuilder<AppUpdateStatus>(
                      valueListenable: AppUpdate.status,
                      builder: (context, status, _) {
                        final available = status.state == UpdateState.available;
                        final current = status.current?.label ?? '';
                        return ListTile(
                          leading: SpinningIcon(
                            CupertinoIcons.arrow_clockwise,
                            spinning: status.busy,
                            color: available ? AppTheme.primaryColor : null,
                          ),
                          title: Text(switch (status.state) {
                            UpdateState.checking => 'Checking for updates…',
                            UpdateState.updating => 'Updating…',
                            UpdateState.available => 'Update available',
                            _ => 'Check for updates',
                          }),
                          subtitle: Text(switch (status.state) {
                            UpdateState.updating =>
                              'The app restarts when it is ready.',
                            UpdateState.available => [
                                if (status.available?.label.isNotEmpty == true)
                                  'Version ${status.available!.label}',
                                ...?status.available?.notes.take(1),
                              ].join(' · ').ifEmpty('Tap to install'),
                            _ => current.isEmpty
                                ? 'Get the latest version of the app'
                                : 'Version $current',
                          }),
                          trailing: available
                              ? FilledButton(
                                  onPressed: AppUpdate.apply,
                                  child: const Text('Update'),
                                )
                              : null,
                          enabled: !status.busy,
                          onTap: _checkForUpdate,
                        );
                      },
                    ),
                  ]),
                _section(null, [
                  if (!saas && sheetId != null)
                    ListTile(
                      leading:
                          const Icon(CupertinoIcons.arrow_right_arrow_left),
                      title: const Text('Use a different spreadsheet'),
                      onTap: _switchSpreadsheet,
                    ),
                  ListTile(
                    leading: const Icon(CupertinoIcons.square_arrow_right,
                        color: AppTheme.errorColor),
                    title: const Text('Sign out',
                        style: TextStyle(color: AppTheme.errorColor)),
                    onTap: _signOut,
                  ),
                ]),
                const BuiltByFooter(),
              ],
            ),
          ),
        );
      }),
    );
  }
}

/// Opens the spreadsheet in the Google Sheets app when it is installed,
/// otherwise in the browser. Each attempt is tried in turn because a
/// platform may refuse a launch mode it does not support.
@visibleForTesting
Future<bool> openGoogleSheet(String sheetId,
    {Future<bool> Function(Uri url, LaunchMode mode)? launch,
    TargetPlatform? platform,
    bool? isWeb}) async {
  final open = launch ?? (url, mode) => launchUrl(url, mode: mode);
  final web = Uri.https('docs.google.com', '/spreadsheets/d/$sheetId/edit');
  Future<bool> attempt(Uri url, LaunchMode mode) async {
    try {
      return await open(url, mode);
    } catch (_) {
      return false;
    }
  }

  if (isWeb ?? kIsWeb) {
    // A new tab; phones hand Sheets links to the app when it is installed.
    return attempt(web, LaunchMode.externalApplication);
  }
  final os = platform ?? defaultTargetPlatform;
  if (os == TargetPlatform.android || os == TargetPlatform.iOS) {
    // The Sheets app claims docs.google.com/spreadsheets links. This mode
    // opens only a non-browser app, and reports false when there is none.
    if (await attempt(web, LaunchMode.externalNonBrowserApplication)) {
      return true;
    }
    if (os == TargetPlatform.iOS &&
        await attempt(
            Uri.parse('googlesheets://docs.google.com/spreadsheets/d/'
                '$sheetId/edit'),
            LaunchMode.externalApplication)) {
      return true;
    }
  }
  return attempt(web, LaunchMode.externalApplication);
}

/// "Built by" credit at the end of Settings, with tappable contact details.
class BuiltByFooter extends StatelessWidget {
  /// The Percentage Company mark, shown 18 px high.
  static const logo = 'assets/tpc_logo.png';
  static const email = 'hello@thepercentagecompany.com';
  static const phone = '+971563319030';
  static const phoneLabel = '+971 56 331 9030';

  const BuiltByFooter({super.key});

  Widget _link(IconData icon, String label, Uri url) => InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => launchUrl(url),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 14, color: AppTheme.secondaryTextColor),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.secondaryTextColor)),
            ),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
        child: Column(children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const Text('Built by',
                style: TextStyle(
                    fontSize: 13, color: AppTheme.secondaryTextColor)),
            const SizedBox(width: 6),
            Image.asset(logo,
                key: const ValueKey('built-by-logo'),
                height: 18,
                semanticLabel: 'The Percentage Company'),
          ]),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            children: [
              _link(CupertinoIcons.mail, email,
                  Uri(scheme: 'mailto', path: email)),
              _link(CupertinoIcons.phone, phoneLabel,
                  Uri(scheme: 'tel', path: phone)),
            ],
          ),
        ]),
      );
}

extension on String {
  String ifEmpty(String fallback) => isEmpty ? fallback : this;
}

/// Searchable list of currencies; returns the chosen ISO code.
class _CurrencyPicker extends StatefulWidget {
  const _CurrencyPicker();

  @override
  State<_CurrencyPicker> createState() => _CurrencyPickerState();
}

class _CurrencyPickerState extends State<_CurrencyPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.toLowerCase();
    final current = AppCurrency.code;
    final options = [
      // A code saved earlier that is not in the list still shows.
      if (!currencyOptions.any((option) => option.code == current))
        AppCurrency.option(current),
      ...currencyOptions,
    ]
        .where((option) =>
            query.isEmpty ||
            option.code.toLowerCase().contains(query) ||
            option.name.toLowerCase().contains(query))
        .toList();
    return SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Currency',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text(
                    'Used for rent, payments, expenses, receipts, reports and '
                    'reminders, for you and your team. Existing amounts keep '
                    'their numbers; they are not converted.',
                    style: TextStyle(color: AppTheme.secondaryTextColor)),
                const SizedBox(height: 12),
                TextField(
                  autofocus: false,
                  onChanged: (value) => setState(() => _query = value.trim()),
                  decoration: InputDecoration(
                    hintText: 'Search currency or code',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(28),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: options.isEmpty
                ? const Center(child: Text('No matching currency.'))
                : ListView.builder(
                    itemCount: options.length,
                    itemBuilder: (context, index) {
                      final option = options[index];
                      final selected = option.code == current;
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: selected
                              ? AppTheme.primaryColor
                              : AppTheme.primaryColor.withValues(alpha: .08),
                          child: Text(option.symbol,
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: selected
                                      ? Colors.white
                                      : AppTheme.primaryColor)),
                        ),
                        title: Text(option.name),
                        subtitle: Text(
                            AppCurrency.format(1250, currency: option.code)),
                        trailing: selected
                            ? const Icon(Icons.check_circle,
                                color: AppTheme.primaryColor)
                            : Text(option.code,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.secondaryTextColor)),
                        onTap: () => Navigator.pop(context, option.code),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
