/// Public surface of the sync feature (outbox engine, status, consent uploads, conflicts).
library;

export 'application/data_upload.dart' show UploadSource;
export 'application/sync_controller.dart' show SyncState, SyncStatus, syncControllerProvider;
export 'presentation/sync_screens.dart'
    show SyncConflictsScreen, SyncLifecycleListener, SyncSection, UploadConsentScreen;
