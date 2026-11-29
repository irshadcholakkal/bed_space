import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import '../../../data/services/google_sheets_service.dart';
import '../../../data/repositories/sheet_repository.dart';
import '../../../data/services/saas_service.dart';

part 'sheet_event.dart';
part 'sheet_state.dart';

class SheetBloc extends Bloc<SheetEvent, SheetState> {
  final SheetRepository _sheetRepository;

  SheetBloc({
    required SheetRepository sheetRepository,
  })  : _sheetRepository = sheetRepository,
        super(SheetInitial()) {
    on<SheetCreateRequested>(_onSheetCreateRequested);
  }

  Future<void> _onSheetCreateRequested(
    SheetCreateRequested event,
    Emitter<SheetState> emit,
  ) async {
    emit(SheetLoading());
    try {
      final legacyName = SaasService.userId == null
          ? 'BedSpace_${event.userEmail}'
          : 'Bedspace_${SaasService.userId}';
      final sheetName = event.businessName.trim();
      if (sheetName.isEmpty) {
        throw StateError(
            'Enter your business name before creating a workspace.');
      }

      emit(SheetSetupProgress(.35, 'Looking for your spreadsheet…'));
      // 1. Try to find existing sheet first
      String? sheetId = await GoogleSheetsService.findSheetByTitle(
        event.accessToken,
        legacyName,
      );
      sheetId ??= await GoogleSheetsService.findSheetByTitle(
          event.accessToken, sheetName);

      emit(SheetSetupProgress(.50, 'Preparing your spreadsheet and tabs…'));
      // 2. If not found, create new
      sheetId ??= await GoogleSheetsService.createSheet(
        event.accessToken,
        sheetName,
      );

      emit(SheetSetupProgress(.75, 'Preparing your document folder…'));
      final folderId = SaasService.userId == null
          ? null
          : await GoogleSheetsService.ensureDocumentFolder(
              event.accessToken, SaasService.userId!,
              businessName: sheetName);
      emit(SheetSetupProgress(.90, 'Saving your workspace connection…'));
      await _sheetRepository
          .saveSheetId(sheetId, event.userEmail, driveFolderId: folderId)
          .timeout(const Duration(seconds: 20));

      emit(SheetCreated(sheetId: sheetId));
    } catch (e) {
      emit(SheetError(e.toString()));
    }
  }
}
