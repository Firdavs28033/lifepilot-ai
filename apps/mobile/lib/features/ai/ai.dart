/// Public surface of the AI feature (status/consent, API, proposals, shared AI widgets).
library;

export 'application/ai_controller.dart'
    show
        AiAccess,
        AiAvailability,
        AiErrorKind,
        aiAccessProvider,
        aiErrorKind,
        aiProposalActionsProvider;
export 'data/ai_api.dart' show AiApi, aiApiProvider;
export 'domain/ai_models.dart';
export 'presentation/ai_widgets.dart';
export 'presentation/ai_settings.dart' show AiConsentScreen, AiSettingsScreen;
export 'presentation/review_screens.dart'
    show AiReviewScreen, AiReviewsSection, MorningBriefingCard, requestAiPlan, requestGoalBreakdown;
