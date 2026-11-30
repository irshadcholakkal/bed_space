import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/models/billing_snapshot.dart';
import '../../data/models/payment_model.dart';
import '../../data/models/tenant_model.dart';
import '../../data/services/billing_pdf_service.dart';
import '../../data/services/status_message_service.dart';
import '../blocs/management/management_bloc.dart';
import 'package:http/http.dart' as http;
import '../../data/services/saas_service.dart';
import '../../data/services/google_drive_service.dart';
import '../../data/repositories/sheet_repository.dart';
import '../theme/app_theme.dart';
import 'error_info.dart';
import 'form_sheet.dart';

/// Review a WhatsApp message, then open WhatsApp with it (or copy it).
Future<void> showWhatsAppDraft(BuildContext context,
        {required String message, String phone = ''}) =>
    showFormSheet<void>(
        context, (_) => WhatsAppDraft(message: message, phone: phone));

/// The WhatsApp draft sheet. Public for tests.
class WhatsAppDraft extends StatefulWidget {
  final String message, phone;
  const WhatsAppDraft({super.key, required this.message, this.phone = ''});

  @override
  State<WhatsAppDraft> createState() => _WhatsAppDraftState();
}

class _WhatsAppDraftState extends State<WhatsAppDraft> {
  late final _recipient = TextEditingController(text: widget.phone);
  late final _text = TextEditingController(text: widget.message);
  String? _error;

  @override
  void dispose() {
    _recipient.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final uri =
          StatusMessageService.whatsappUri(_text.text, phone: _recipient.text);
      final opened = await launchUrl(uri,
          mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank');
      if (!opened && mounted) {
        setState(() => _error =
            'Could not open WhatsApp. You can copy the message instead.');
      }
    } catch (exception) {
      if (mounted) {
        setState(() => _error = exception is ArgumentError
            ? exception.message.toString()
            : 'Could not open WhatsApp. Copy the message instead.');
      }
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _text.text));
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('Message copied')));
    }
  }

  @override
  Widget build(BuildContext context) => FormSheet(
        title: 'WhatsApp message',
        subtitle: 'Check it, then send it from WhatsApp.',
        error: _error,
        summary: 'PDFs can be attached in WhatsApp after you download or '
            'share them.',
        actionLabel: 'Open WhatsApp',
        onAction: _open,
        secondaryLabel: 'Copy message',
        onSecondary: _copy,
        children: [
          FormSection(title: 'To', children: [
            TextField(
              controller: _recipient,
              keyboardType: TextInputType.phone,
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(
                  labelText: 'Phone',
                  helperText:
                      'With country code. Leave empty to pick a chat in WhatsApp.',
                  prefixIcon: Icon(CupertinoIcons.phone)),
            ),
          ]),
          FormSection(title: 'Message', children: [
            TextField(
              controller: _text,
              minLines: 6,
              maxLines: 14,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                  alignLabelWithHint: true, hintText: 'Message'),
            ),
          ]),
        ],
      );
}

BillingSnapshot billingFromState(
    ManagementLoaded state, TenantModel tenant, String month) {
  final room =
      state.rooms.where((room) => room.roomId == tenant.roomId).firstOrNull;
  final building = state.buildings
      .where((building) => building.buildingId == tenant.buildingId)
      .firstOrNull;
  return BillingSnapshot(
      tenant: tenant,
      month: month,
      buildingName: building?.buildingName ?? 'Building ${tenant.buildingId}',
      roomName: room?.displayName(state.rooms) ?? 'Room ${tenant.roomId}',
      payments: state.payments);
}

Future<void> openTenantWhatsApp(BuildContext context, TenantModel tenant,
    {String? month}) async {
  final state = context.read<ManagementBloc>().state;
  if (state is! ManagementLoaded) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Tenant data is still loading. Please try again.')));
    return;
  }
  await showWhatsAppDraft(context,
      phone: tenant.phone,
      message: StatusMessageService.paymentStatus(billingFromState(state,
          tenant, month ?? DateFormat('yyyy-MM').format(DateTime.now()))));
}

Future<void> openTenantSharing(BuildContext context, TenantModel tenant,
    {String? month, PaymentModel? payment}) async {
  final state = context.read<ManagementBloc>().state;
  if (state is! ManagementLoaded) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Tenant data is still loading. Please try again.')));
    return;
  }
  final bill = billingFromState(
      state,
      tenant,
      payment?.paymentMonth ??
          month ??
          DateFormat('yyyy-MM').format(DateTime.now()));
  await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => BillingActionsScreen(
          bill: bill,
          selectedPayment: payment,
          monthBill: (key) => billingFromState(state, tenant, key))));
}

const _line = Color(0xFFEDEDED);
const _whatsApp = Color(0xff128c7e);

/// Messages, the invoice and receipts for one tenant and month.
class BillingActionsScreen extends StatefulWidget {
  final BillingSnapshot bill;

  /// Opened from one payment: that receipt is shown first.
  final PaymentModel? selectedPayment;

  /// Builds another month's bill, so the month can be changed here.
  final BillingSnapshot Function(String month)? monthBill;

  /// Replaceable in tests.
  final DateTime Function() clock;
  const BillingActionsScreen(
      {super.key,
      required this.bill,
      this.selectedPayment,
      this.monthBill,
      this.clock = DateTime.now});
  @override
  State<BillingActionsScreen> createState() => _BillingActionsScreenState();
}

class _BillingActionsScreenState extends State<BillingActionsScreen> {
  late BillingSnapshot _bill = widget.bill;
  bool busy = false;

  void _shiftMonth(int by) {
    final next = DateTime(_bill.period.year, _bill.period.month + by);
    setState(
        () => _bill = widget.monthBill!(DateFormat('yyyy-MM').format(next)));
  }

  Future<void> document(
      {PaymentModel? payment, bool print = false, bool drive = false}) async {
    setState(() => busy = true);
    try {
      final bytes = await BillingPdfService.generate(_bill, payment: payment);
      final name =
          '${payment == null ? _bill.invoiceNumber : BillingSnapshot.receiptNumber(payment)}.pdf';
      if (drive) {
        final userId = SaasService.userId;
        final token = await SheetRepository().getToken();
        if (userId == null || token == null) {
          throw StateError('Connect Google before saving documents.');
        }
        final binding = await SaasService.client
            .from('storage_bindings')
            .select('drive_folder_id')
            .eq('user_id', userId)
            .single();
        final folder = binding['drive_folder_id'] as String?;
        if (folder == null) {
          throw StateError('Reconnect Google to set up your document folder.');
        }
        final client = http.Client();
        try {
          await GoogleDriveService(client).uploadPdf(
              token: token, folderId: folder, filename: name, bytes: bytes);
        } finally {
          client.close();
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Saved a PDF copy to your Google Drive folder.')));
        }
      } else if (print) {
        await Printing.layoutPdf(name: name, onLayout: (_) async => bytes);
      } else {
        await Printing.sharePdf(bytes: bytes, filename: name);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Could not create the document. ${friendlyMessage(error)}')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _draft(String message) =>
      showWhatsAppDraft(context, message: message, phone: _bill.tenant.phone);

  @override
  Widget build(BuildContext context) {
    final bill = _bill;
    final now = widget.clock();
    final selected = widget.selectedPayment;
    final payments = [
      if (selected != null && selected.paymentMonth == bill.month) selected,
      ...bill.payments.where((p) => p.paymentId != selected?.paymentId),
    ];
    final status = bill.status(now);
    final late = status == 'Overdue' ||
        (status == 'Partially paid' &&
            DateUtils.dateOnly(now).isAfter(bill.dueDate));
    final statusColor = switch (status) {
      'Paid' || 'Overpaid' => AppTheme.successColor,
      _ when late => AppTheme.errorColor,
      'Unpaid' => AppTheme.secondaryTextColor,
      _ => Colors.orange,
    };
    final statusText = status == 'Unpaid'
        ? 'Due ${DateFormat('d MMM').format(bill.dueDate)}'
        : status;
    final showCheckout =
        !bill.tenant.active || bill.tenant.checkoutDate != null;
    // The message most likely needed comes first.
    final messages = [
      if (bill.due > 0)
        _Message(
            CupertinoIcons.bell,
            'Rent reminder',
            'Asks for ${formatMoney(bill.due)}, due '
                '${DateFormat('d MMM').format(bill.dueDate)}',
            () => _draft(StatusMessageService.rentReminder(bill))),
      _Message(
          CupertinoIcons.doc_text,
          'Payment status',
          'Paid ${formatMoney(bill.paid)} of ${formatMoney(bill.rent)}'
              '${bill.due > 0 ? ' · ${formatMoney(bill.due)} left' : ''}',
          () => _draft(StatusMessageService.paymentStatus(bill, now: now))),
      if (showCheckout)
        _Message(
            CupertinoIcons.arrow_right_square,
            'Check-out summary',
            bill.tenant.active ? 'Scheduled check-out date' : 'Checked out',
            () => _draft(StatusMessageService.checkout(bill, now: now))),
    ];

    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        backgroundColor: AppTheme.backgroundColor,
        scrolledUnderElevation: 0,
        title: const Text('Messages & documents'),
        bottom: busy
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          // Who and which month.
          _Card(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(bill.tenant.tenantName,
                        style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textColor)),
                    Text('${bill.roomName} · ${bill.buildingName}',
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.secondaryTextColor)),
                    const SizedBox(height: 8),
                    Row(children: [
                      if (widget.monthBill != null)
                        IconButton(
                            tooltip: 'Previous month',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _shiftMonth(-1),
                            icon: const Icon(CupertinoIcons.chevron_left,
                                size: 18)),
                      Expanded(
                        child: Text(bill.monthLabel,
                            key: const ValueKey('bill-month'),
                            style: const TextStyle(
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textColor)),
                      ),
                      if (widget.monthBill != null)
                        IconButton(
                            tooltip: 'Next month',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _shiftMonth(1),
                            icon: const Icon(CupertinoIcons.chevron_right,
                                size: 18)),
                    ]),
                    Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: .1),
                                borderRadius: BorderRadius.circular(8)),
                            child: Text(statusText,
                                style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: statusColor)),
                          ),
                          Text(
                              bill.due > 0
                                  ? '${formatMoney(bill.due)} left of ${formatMoney(bill.rent)}'
                                  : 'Rent ${formatMoney(bill.rent)}',
                              style: const TextStyle(
                                  fontSize: 13,
                                  color: AppTheme.secondaryTextColor)),
                        ]),
                  ]),
            ),
          ]),
          const _Title('Send on WhatsApp'),
          _Card(children: [
            for (final message in messages)
              ListTile(
                onTap: message.onTap,
                leading: CircleAvatar(
                    radius: 18,
                    backgroundColor: _whatsApp.withValues(alpha: .1),
                    child: Icon(message.icon, size: 18, color: _whatsApp)),
                title: Text(message.title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(message.preview),
                trailing: const Icon(CupertinoIcons.chevron_right,
                    size: 16, color: AppTheme.secondaryTextColor),
              ),
          ]),
          const _Title('Rent invoice'),
          _Card(children: [
            ListTile(
              leading: const CircleAvatar(
                  radius: 18,
                  backgroundColor: Color(0x14007AFF),
                  child: Icon(CupertinoIcons.doc_richtext,
                      size: 18, color: AppTheme.primaryColor)),
              title: Text('Invoice · ${bill.monthLabel}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                  '${bill.invoiceNumber} · ${formatMoney(bill.rent)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                    onPressed: busy ? null : () => document(),
                    icon: Icon(
                        kIsWeb
                            ? CupertinoIcons.arrow_down_doc
                            : CupertinoIcons.share,
                        size: 18),
                    label: Text(kIsWeb ? 'Download' : 'Share')),
                OutlinedButton.icon(
                    onPressed: busy ? null : () => document(print: true),
                    icon: const Icon(CupertinoIcons.printer, size: 18),
                    label: const Text('Print')),
                if (SaasService.userId != null)
                  OutlinedButton.icon(
                      onPressed: busy ? null : () => document(drive: true),
                      icon: const Icon(CupertinoIcons.cloud_upload, size: 18),
                      label: const Text('Save to Drive')),
              ]),
            ),
          ]),
          _Title('Payment receipts', count: payments.length),
          _Card(children: [
            if (payments.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'No payments for this month yet. Record one to make a '
                    'receipt.',
                    style: TextStyle(color: AppTheme.secondaryTextColor)),
              ),
            for (final payment in payments)
              _ReceiptRow(
                payment: payment,
                highlighted: payment.paymentId == selected?.paymentId,
                busy: busy,
                onWhatsApp: payment.paymentId == null ||
                        payment.paymentId!.isEmpty
                    ? null
                    : () => _draft(StatusMessageService.receipt(bill, payment)),
                onShare: () => document(payment: payment),
                onPrint: () => document(payment: payment, print: true),
                onDrive: SaasService.userId == null
                    ? null
                    : () => document(payment: payment, drive: true),
              ),
          ]),
        ],
      ),
    );
  }
}

class _Message {
  final IconData icon;
  final String title, preview;
  final VoidCallback onTap;
  const _Message(this.icon, this.title, this.preview, this.onTap);
}

class _Title extends StatelessWidget {
  final String title;
  final int? count;
  const _Title(this.title, {this.count});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Text(
            '${title.toUpperCase()}${count == null || count == 0 ? '' : ' · $count'}',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: AppTheme.secondaryTextColor)),
      );
}

class _Card extends StatelessWidget {
  final List<Widget> children;
  const _Card({required this.children});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _line)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 16, color: _line),
            children[i],
          ],
        ]),
      );
}

class _ReceiptRow extends StatelessWidget {
  final PaymentModel payment;
  final bool highlighted, busy;
  final VoidCallback? onWhatsApp, onDrive;
  final VoidCallback onShare, onPrint;
  const _ReceiptRow(
      {required this.payment,
      required this.highlighted,
      required this.busy,
      required this.onWhatsApp,
      required this.onShare,
      required this.onPrint,
      required this.onDrive});

  @override
  Widget build(BuildContext context) => Container(
        color:
            highlighted ? AppTheme.primaryColor.withValues(alpha: .04) : null,
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(formatMoney(payment.amount),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: AppTheme.textColor)),
            ),
            Text(DateFormat('d MMM yyyy').format(payment.paidDate),
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.secondaryTextColor)),
          ]),
          if (payment.discount > 0)
            Text('+ ${formatMoney(payment.discount)} discount',
                style: const TextStyle(
                    fontSize: 12, color: AppTheme.secondaryTextColor)),
          Wrap(children: [
            TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: _whatsApp),
                onPressed: busy ? null : onWhatsApp,
                icon: const Icon(CupertinoIcons.chat_bubble, size: 16),
                label: const Text('WhatsApp')),
            TextButton.icon(
                onPressed: busy ? null : onShare,
                icon: Icon(
                    kIsWeb
                        ? CupertinoIcons.arrow_down_doc
                        : CupertinoIcons.share,
                    size: 16),
                label: Text(kIsWeb ? 'Download' : 'Share')),
            TextButton.icon(
                onPressed: busy ? null : onPrint,
                icon: const Icon(CupertinoIcons.printer, size: 16),
                label: const Text('Print')),
            if (onDrive != null)
              TextButton.icon(
                  onPressed: busy ? null : onDrive,
                  icon: const Icon(CupertinoIcons.cloud_upload, size: 16),
                  label: const Text('Drive')),
          ]),
        ]),
      );
}
