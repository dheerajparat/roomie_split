class UpiValidationResult {
  final bool valid;
  final bool verified;
  final String normalized;
  final String? pspName;
  final String message;

  const UpiValidationResult({
    required this.valid,
    required this.verified,
    required this.normalized,
    this.pspName,
    required this.message,
  });
}

class UpiHelper {
  static final RegExp _upiRegex = RegExp(
    r'^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}@[a-zA-Z0-9]{2,32}$',
  );

  static const Map<String, String> pspHandles = {
    'okicici': 'ICICI Bank (Google Pay)',
    'okaxis': 'Axis Bank (Google Pay)',
    'oksbi': 'SBI (Google Pay)',
    'okhdfcbank': 'HDFC Bank (Google Pay)',
    'ybl': 'Yes Bank (PhonePe)',
    'ibl': 'ICICI Bank (PhonePe)',
    'axl': 'Axis Bank (PhonePe)',
    'paytm': 'Paytm Payments Bank',
    'ptsbi': 'SBI (Paytm)',
    'pthdfc': 'HDFC Bank (Paytm)',
    'ptaxis': 'Axis Bank (Paytm)',
    'ptys': 'Yes Bank (Paytm)',
    'upi': 'BHIM / NPCI',
    'apl': 'Amazon Pay (Axis)',
    'rapl': 'Amazon Pay (RBL)',
    'fampay': 'FamPay',
    'naviaxis': 'Navi (Axis Bank)',
    'superyes': 'Super.money (Yes Bank)',
    'slice': 'Slice UPI',
    'ikwik': 'MobiKwik',
    'sbi': 'State Bank of India',
    'icici': 'ICICI Bank',
    'hdfcbank': 'HDFC Bank',
    'axisbank': 'Axis Bank',
    'kotak': 'Kotak Mahindra Bank',
    'pnb': 'Punjab National Bank',
    'barodampay': 'Bank of Baroda',
    'cnrb': 'Canara Bank',
    'uboi': 'Union Bank of India',
    'indus': 'IndusInd Bank',
    'federal': 'Federal Bank',
    'yesbank': 'Yes Bank',
    'idbi': 'IDBI Bank',
    'jio': 'JioPay',
    'airtel': 'Airtel Payments Bank',
    'jupiteraxis': 'Jupiter (Axis Bank)',
    'fi': 'Fi Money',
    'postbank': 'India Post Payments Bank',
  };

  static const List<String> quickHandles = [
    'okicici',
    'oksbi',
    'okaxis',
    'ybl',
    'ibl',
    'paytm',
    'upi',
  ];

  static String? normalizePhone(String? raw) {
    if (raw == null) return null;
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 12 && digits.startsWith('91')) {
      digits = digits.substring(2);
    }
    if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    if (digits.length < 10 || digits.length > 15) return null;
    return digits;
  }

  static UpiValidationResult validateUpiId(String? raw) {
    final cleaned = (raw ?? '').trim().toLowerCase();
    if (cleaned.isEmpty) {
      return const UpiValidationResult(
        valid: false,
        verified: false,
        normalized: '',
        message: 'Enter a UPI ID like name@okicici.',
      );
    }
    if (!_upiRegex.hasMatch(cleaned)) {
      return UpiValidationResult(
        valid: false,
        verified: false,
        normalized: cleaned,
        message: 'Invalid format. Use name@bankhandle (no spaces).',
      );
    }
    final handle = cleaned.split('@')[1];
    final psp = pspHandles[handle];
    if (psp != null) {
      return UpiValidationResult(
        valid: true,
        verified: true,
        normalized: cleaned,
        pspName: psp,
        message: 'Verified handle • $psp',
      );
    }
    return UpiValidationResult(
      valid: true,
      verified: false,
      normalized: cleaned,
      pspName: '@$handle',
      message: 'Valid UPI format (@$handle)',
    );
  }

  static String _sanitizeQueryValue(String value, {int maxRunes = 50}) {
    final collapsed = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.runes.length <= maxRunes) return collapsed;
    return String.fromCharCodes(collapsed.runes.take(maxRunes)).trim();
  }

  /// Builds a standard NPCI UPI payment URI for QR codes and UPI app deep links.
  ///
  /// Uses RFC 3986 encoding (spaces as `%20`, never `+`) and keeps the literal
  /// `@` in `pa` (never `%40`), which strict Android UPI app intent handlers expect.
  static Uri buildUpiPayUri({
    required String upiId,
    required String payeeName,
    required double amount,
    String note = 'RoomieSplit Settlement',
  }) {
    final cleanUpi = upiId.trim().toLowerCase();
    final encodedPa = Uri.encodeComponent(cleanUpi).replaceAll('%40', '@');

    final sanitizedName = _sanitizeQueryValue(payeeName);
    final cleanName = sanitizedName.isEmpty
        ? 'RoomieSplit User'
        : sanitizedName;

    final sanitizedNote = _sanitizeQueryValue(note);
    final cleanNote = sanitizedNote.isEmpty
        ? 'RoomieSplit Settlement'
        : sanitizedNote;

    final formattedAmount =
        (amount.isFinite && amount > 0) ? amount.toStringAsFixed(2) : '0.00';

    final query =
        'pa=$encodedPa'
        '&pn=${Uri.encodeComponent(cleanName)}'
        '&am=$formattedAmount'
        '&cu=INR'
        '&tn=${Uri.encodeComponent(cleanNote)}';

    return Uri.parse('upi://pay?$query');
  }
}
