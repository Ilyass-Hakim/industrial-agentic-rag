/// The Supabase project of the app. The publishable key is meant to be shipped in
/// apps: it only gives the access allowed by the project's security rules.
class SupabaseConfig {
  SupabaseConfig._();

  static const url = 'https://odbklmocftfvhuryyfax.supabase.co';
  static const publishableKey = 'sb_publishable_bhTUyxj_3X38lt0KUEAPvg_mfSMU23Z';

  /// Where the password reset e-mail sends a phone back to the app.
  static const passwordResetLink = 'com.ilyasshakim.smartplant://reset-password';
}
