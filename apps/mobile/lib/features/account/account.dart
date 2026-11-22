/// Public surface of the account feature (identity, sessions, local workspaces).
library;

export 'application/account_controller.dart'
    show accountApiProvider, accountControllerProvider, authenticatedApiClientProvider;
export 'domain/account.dart' show AccountState, AccountStatus, AccountUser;
export 'presentation/account_forms.dart'
    show
        AccountWelcomeScreen,
        AddEmailScreen,
        ForgotPasswordScreen,
        RegisterScreen,
        ResetPasswordScreen,
        SignInScreen,
        VerifyEmailScreen;
export 'presentation/connected_accounts.dart' show ConnectedAccountsScreen;
export 'presentation/account_settings.dart'
    show
        AccountDataScreen,
        AccountSection,
        ChangePasswordScreen,
        SessionsScreen,
        showWorkspaceChoice;
