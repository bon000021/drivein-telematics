// App theme, locale, translation lookup, and design tokens. Extracted from
// main.dart as part of the core/ refactor. Kept here (not in models.dart)
// because these depend on Flutter Material and SharedPreferences, while
// models.dart is intentionally light on dependencies.

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ── Theme ─────────────────────────────────────────────────────────────────────

class ThemeNotifier extends ChangeNotifier {
  bool _isDark = true;
  bool get isDark => _isDark;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _isDark = prefs.getBool('is_dark_mode') ?? true;
    notifyListeners();
  }

  Future<void> toggle() async {
    _isDark = !_isDark;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_dark_mode', _isDark);
    notifyListeners();
  }
}

final ThemeNotifier themeNotifier = ThemeNotifier();

// ── Locale ────────────────────────────────────────────────────────────────────

enum AppLanguage { en, hi }

class LocaleNotifier extends ChangeNotifier {
  AppLanguage _lang = AppLanguage.en;
  AppLanguage get lang => _lang;
  bool get isHindi => _lang == AppLanguage.hi;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString('app_language');
    _lang = v == 'hi' ? AppLanguage.hi : AppLanguage.en;
    notifyListeners();
  }

  Future<void> set(AppLanguage lang) async {
    if (_lang == lang) return;
    _lang = lang;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_language', lang == AppLanguage.hi ? 'hi' : 'en');
    notifyListeners();
  }
}

final LocaleNotifier localeNotifier = LocaleNotifier();

// Simple key-based translation lookup. Keys are English; Hindi entries are
// populated inline for strings that are shown to the user.
const Map<String, String> _hi = {
  // Bottom nav
  'Home': 'होम',
  'Drive': 'ड्राइव',
  'Learn': 'सीखें',
  'Community': 'समुदाय',
  'Insurance': 'बीमा',
  'Profile': 'प्रोफ़ाइल',

  // Trip screen
  'Start Trip': 'यात्रा शुरू करें',
  'Stop Trip': 'यात्रा रोकें',
  'Calibrating…': 'कैलिब्रेट हो रहा है…',
  'Waiting for location…': 'लोकेशन का इंतज़ार…',
  'Location Required': 'लोकेशन आवश्यक है',
  'DriveIn needs location access\nto track your trips.':
      'यात्राओं को ट्रैक करने के लिए\nDriveIn को लोकेशन एक्सेस चाहिए।',
  'Enable Location': 'लोकेशन चालू करें',
  'Location Off': 'लोकेशन बंद',
  "Looks like you're driving!": 'लगता है आप ड्राइव कर रहे हैं!',
  'Start tracking your trip?': 'यात्रा ट्रैक करना शुरू करें?',
  'Start': 'शुरू',
  'Report an incident': 'घटना रिपोर्ट करें',
  'Stop the trip before going back.': 'वापस जाने से पहले यात्रा रोकें।',

  // Settings
  'Settings': 'सेटिंग्स',
  'APPEARANCE': 'दिखावट',
  'DRIVING': 'ड्राइविंग',
  'LANGUAGE': 'भाषा',
  'NOTIFICATIONS': 'सूचनाएं',
  'PRIVACY': 'गोपनीयता',
  'ABOUT': 'के बारे में',
  'Appearance': 'दिखावट',
  'Dark': 'डार्क',
  'Light': 'लाइट',
  'Learning Mode': 'लर्निंग मोड',
  'Coach will guide you while driving':
      'ड्राइविंग के दौरान कोच मार्गदर्शन करेगा',
  'Silent mode — scores only': 'साइलेंट मोड — केवल स्कोर',
  'Voice assistant': 'वॉयस असिस्टेंट',
  'Spoken cues during your trip': 'यात्रा के दौरान आवाज़ संकेत',
  'Silent — on-screen feedback only':
      'मौन — केवल स्क्रीन पर फ़ीडबैक',
  'Language': 'भाषा',
  'English': 'अंग्रेज़ी',
  'Hindi': 'हिंदी',
  'Trip completed alerts': 'यात्रा पूरी होने की सूचनाएं',
  'Notify me when a trip ends': 'यात्रा खत्म होने पर सूचित करें',
  'Driving detected alerts': 'ड्राइविंग पहचान सूचनाएं',
  'Prompt to start tracking when I drive':
      'ड्राइविंग करते समय ट्रैकिंग शुरू करने का संकेत',
  'Weekly summary': 'साप्ताहिक सारांश',
  'Recap every Sunday morning': 'हर रविवार सुबह सारांश',
  'Location tracking': 'लोकेशन ट्रैकिंग',
  'Always · while in use': 'हमेशा · उपयोग के दौरान',
  'Share anonymous data': 'अनाम डेटा साझा करें',
  'Helps improve DriveIn for everyone':
      'सभी के लिए DriveIn को बेहतर बनाने में मदद करता है',
  'App version': 'ऐप संस्करण',
  'Build': 'बिल्ड',
  'Terms of Service': 'सेवा की शर्तें',
  'Privacy Policy': 'गोपनीयता नीति',

  // Beta
  'Beta Testing': 'बीटा टेस्टिंग',
  'Reset app?': 'ऐप रीसेट करें?',
  'Deletes all trips, beta sessions, achievements and lesson progress. Your account trip count returns to zero. This cannot be undone.':
      'सभी यात्राएं, बीटा सत्र, उपलब्धियां और पाठ प्रगति हट जाएंगी। आपके खाते की यात्रा गिनती शून्य हो जाएगी। यह पूर्ववत नहीं किया जा सकता।',
  'Cancel': 'रद्द करें',
  'Reset': 'रीसेट',
  'App data reset.': 'ऐप डेटा रीसेट किया गया।',

  // HomeScreen
  'Add your vehicle to get a verified score':
      'सत्यापित स्कोर पाने के लिए अपना वाहन जोड़ें',
  'Add Now': 'अभी जोड़ें',
  'Good morning': 'शुभ प्रभात',
  'Good afternoon': 'नमस्कार',
  'Good evening': 'शुभ संध्या',
  'Add your name': 'अपना नाम जोड़ें',
  'LIFETIME AVERAGE': 'कुल औसत',
  'No trips yet': 'अभी कोई यात्रा नहीं',
  'Excellent Driver': 'उत्कृष्ट चालक',
  'Good Driver': 'अच्छे चालक',
  'Fair Driver': 'सामान्य चालक',
  'Cautious Driver': 'सतर्क चालक',
  'Needs Improvement': 'सुधार की ज़रूरत',
  'Drive Safer': 'सुरक्षित चलाएं',
  'Trips': 'यात्राएं',
  'Distance': 'दूरी',
  'Time': 'समय',
  'Report Hazard': 'खतरा रिपोर्ट करें',
  'View History': 'इतिहास देखें',
  'LAST TRIP': 'पिछली यात्रा',
  'COMMUNITY ACTIVITY': 'समुदाय गतिविधि',
  'Complete your first trip to see stats here.':
      'यहाँ आँकड़े देखने के लिए अपनी पहली यात्रा पूरी करें।',
  'Hazard Reports Near You': 'आपके पास के खतरे',
  'Tap to view community hazard map':
      'समुदाय खतरा मानचित्र देखने के लिए टैप करें',
  'Today': 'आज',
  'Yesterday': 'कल',

  // Weekly progress pill
  'THIS WEEK': 'इस सप्ताह',
  'WEEKLY GOAL': 'साप्ताहिक लक्ष्य',
  'day streak': 'दिन की लय',
  'avg / 100': '100 में से औसत',
  'vs last week': 'पिछले सप्ताह से',
  'Hide weekly progress': 'साप्ताहिक प्रगति छुपाएं',
  'Show weekly progress': 'साप्ताहिक प्रगति दिखाएं',
  'Hidden — re-enable in Settings.':
      'छुपा हुआ — सेटिंग्स में फिर से चालू करें।',
  "You're driving smoother than last week.":
      'पिछले सप्ताह से आप सहज चला रहे हैं।',
  'This week needs a steadier hand.':
      'इस सप्ताह और स्थिर हाथ चाहिए।',
  'Holding steady from last week.':
      'पिछले सप्ताह जैसा ही चल रहा है।',
  'Take your first trip to see your weekly trend.':
      'अपनी पहली यात्रा करें ताकि साप्ताहिक रुझान दिखे।',
  'Welcome — this is your first week.':
      'स्वागत है — यह आपका पहला सप्ताह है।',
  "You're braking smoother this week. Keep it up.":
      'इस सप्ताह आपकी ब्रेकिंग पहले से सहज है। जारी रखें।',
  "Small gains add up. You're trending up.":
      'छोटे सुधार जुड़ते हैं। आप ऊपर जा रहे हैं।',
  'Steady week — try one mindful trip a day.':
      'स्थिर सप्ताह — रोज़ एक सजग यात्रा करें।',
  'Slight dip. A calmer drive home tomorrow could fix it.':
      'थोड़ी गिरावट। कल घर का सफ़र शांत रखिए।',
  'Heavier braking this week. Ease into stops.':
      'इस सप्ताह कठोर ब्रेकिंग। रुकाव धीमे लीजिए।',

  // TripSummaryScreen — V4 (map-first editorial)
  'TRIP SCORE': 'यात्रा स्कोर',
  'DURATION': 'अवधि',
  'DISTANCE': 'दूरी',
  'MAX': 'अधिकतम',
  'INSURANCE': 'बीमा',
  'Smoothness': 'सहजता',
  'Speed management': 'गति प्रबंधन',
  'Context': 'परिस्थिति',
  'Trip applied to profile': 'यात्रा प्रोफ़ाइल में जोड़ी गई',
  'New trip': 'नई यात्रा',
  'Share trip': 'यात्रा साझा करें',
  'View history': 'इतिहास देखें',

  // TripSummaryScreen
  'Trip Summary': 'यात्रा सारांश',
  'Smooth': 'सहज',
  'Excellent control. Keep it up.': 'उत्कृष्ट नियंत्रण। इसे बनाए रखें।',
  'out of 100': '100 में से',
  'Duration': 'अवधि',
  'Max km/h': 'अधिकतम किमी/घंटा',
  'Events': 'घटनाएं',
  'Harsh Braking': 'कठोर ब्रेकिंग',
  'Harsh Acceleration': 'कठोर त्वरण',
  'Sharp Turns': 'तीखे मोड़',
  'Speeding': 'तेज़ गति',
  'Route': 'रास्ता',
  'No route recorded': 'कोई रास्ता दर्ज नहीं',
  'FROM': 'कहाँ से',
  'TO': 'कहाँ तक',
  'Trip Start': 'यात्रा शुरू',
  'Trip End': 'यात्रा समाप्त',
  'Insurance Score': 'बीमा स्कोर',
  'This trip contributes to your profile':
      'यह यात्रा आपकी प्रोफ़ाइल में जुड़ती है',
  'Share Trip': 'यात्रा साझा करें',
  'Export PDF': 'PDF निर्यात',
  'New Trip': 'नई यात्रा',
  'Beta Data': 'बीटा डेटा',
  'Label this session…': 'इस सत्र को नाम दें…',
  'Saved': 'सहेजा गया',
  'Save Name': 'नाम सहेजें',
  'Share CSV': 'CSV साझा करें',
  'PDF export coming soon.': 'PDF निर्यात जल्द ही आ रहा है।',

  // ── AccountScreen (Part 2.5 Hindi coverage pass, 2026-05-26) ────────
  'Edit Name': 'नाम बदलें',
  'Save': 'सहेजें',
  'Verified Driver': 'सत्यापित ड्राइवर',
  'No trips yet — start your first trip!':
      'अभी कोई यात्रा नहीं — अपनी पहली यात्रा शुरू करें!',
  'WhatsApp Trip Summaries': 'WhatsApp यात्रा सारांश',
  'Receive a summary after each trip': 'हर यात्रा के बाद सारांश पाएँ',
  'Sensor logs · Threshold analysis': 'सेंसर लॉग · थ्रेसहोल्ड विश्लेषण',
  'Sign Out': 'साइन आउट',
  'Tap to re-verify': 'पुनः सत्यापन के लिए टैप करें',
  'Add Your Vehicle': 'अपना वाहन जोड़ें',
  'Select type and verify registration':
      'प्रकार चुनें और पंजीकरण सत्यापित करें',
  'Waiting for your location — try again in a moment.':
      'आपकी लोकेशन की प्रतीक्षा है — एक पल में फिर से कोशिश करें।',
  'Could not fetch route. Try again.':
      'रास्ता नहीं मिल पाया। फिर से कोशिश करें।',
};

String t(String key) => localeNotifier.isHindi ? (_hi[key] ?? key) : key;

// ── Design tokens ─────────────────────────────────────────────────────────────

Color get appBg      => themeNotifier.isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7);
Color get cardBg     => themeNotifier.isDark ? const Color(0xFF2C2C2E) : const Color(0xFFFFFFFF);
Color get card2Bg    => themeNotifier.isDark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
Color get labelText   => themeNotifier.isDark ? const Color(0xFF8E8E93) : const Color(0xFF6C6C70);
Color get primaryText => themeNotifier.isDark ? const Color(0xFFEEEEEE) : const Color(0xFF1C1C1E);

// Brand saffron accent — unchanged across themes.
const Color brandSaffron = Color(0xFFFF9500);
// Kept as an alias so legacy references continue to resolve to the new accent.
const Color accentBlue    = brandSaffron;

// ── Map style ─────────────────────────────────────────────────────────────────
// Light mode passes '' so GoogleMap falls back to its default styling.

const _mapStyle = '''[
  {"elementType":"geometry","stylers":[{"color":"#1d2c4d"}]},
  {"elementType":"labels.text.fill","stylers":[{"color":"#8ec3b9"}]},
  {"elementType":"labels.text.stroke","stylers":[{"color":"#1a3646"}]},
  {"featureType":"landscape.natural","elementType":"geometry","stylers":[{"color":"#023e58"}]},
  {"featureType":"poi","elementType":"geometry","stylers":[{"color":"#283d6a"}]},
  {"featureType":"poi.park","elementType":"geometry.fill","stylers":[{"color":"#023e58"}]},
  {"featureType":"road","elementType":"geometry","stylers":[{"color":"#304a7d"}]},
  {"featureType":"road.highway","elementType":"geometry","stylers":[{"color":"#2c6675"}]},
  {"featureType":"road.highway","elementType":"labels.text.fill","stylers":[{"color":"#b0d5ce"}]},
  {"featureType":"water","elementType":"geometry","stylers":[{"color":"#0e1626"}]},
  {"featureType":"water","elementType":"labels.text.fill","stylers":[{"color":"#4e6d70"}]}
]''';

String get activeMapStyle => themeNotifier.isDark ? _mapStyle : '';

// ── Brand wordmark ────────────────────────────────────────────────────────────

/// Renders the "DriveIn" wordmark with a white "Drive" and a saffron "In".
/// Size tiers: 36 (splash/home idle), 22 (top bar during trip), 18 (nav bar).
Widget driveInLogo({double fontSize = 36, FontWeight fontWeight = FontWeight.w700}) {
  return RichText(
    text: TextSpan(
      children: [
        TextSpan(
          text: 'Drive',
          style: TextStyle(
            color: const Color(0xFFF2F2F7),
            fontSize: fontSize,
            fontWeight: fontWeight,
            letterSpacing: -1.0,
          ),
        ),
        TextSpan(
          text: 'In',
          style: TextStyle(
            color: brandSaffron,
            fontSize: fontSize,
            fontWeight: fontWeight,
            letterSpacing: -1.0,
          ),
        ),
      ],
    ),
  );
}
