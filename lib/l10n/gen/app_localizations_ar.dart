// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr([String locale = 'ar']) : super(locale);

  @override
  String get appTitle => 'تشخيص أومنيفو';

  @override
  String get diagnosticBanner => 'إصدار تشخيصي هندسي — ليس واجهة المنتج';

  @override
  String get tabDevices => 'الأجهزة';

  @override
  String get tabDevice => 'الجهاز';

  @override
  String get tabLogs => 'السجلات';

  @override
  String get switchLanguage => 'English';

  @override
  String get scan => 'فحص الشبكة';

  @override
  String get scanning => 'جارٍ الفحص…';

  @override
  String get stopScan => 'إيقاف';

  @override
  String get noDevicesFound =>
      'لم يتم العثور على أجهزة بعد. تأكد من تشغيل التلفاز واتصاله بنفس شبكة Wi-Fi، أو أدخل عنوان IP الخاص به.';

  @override
  String get manualHostLabel => 'عنوان IP للتلفاز';

  @override
  String get manualHostHint => 'مثال: 192.168.1.20';

  @override
  String get connect => 'اتصال';

  @override
  String get invalidHost => 'أدخل عنوان IPv4/IPv6 أو اسم مضيف صالحًا';

  @override
  String get showSimulated => 'إظهار الجهاز المُحاكى';

  @override
  String get simulated => 'مُحاكاة';

  @override
  String get discoveryErrors => 'مشكلات الاكتشاف';

  @override
  String get ssdpHintIos =>
      'إذا لم يعثر الفحص على شيء في iPhone فقد يكون البث المتعدد محظورًا (بانتظار صلاحية Apple). استخدم عنوان IP بدلًا من ذلك.';

  @override
  String get noDeviceSelected => 'لم يتم اختيار جهاز. اختر جهازًا من تبويب الأجهزة.';

  @override
  String get connection => 'الاتصال';

  @override
  String get pairing => 'الاقتران';

  @override
  String get reconnect => 'إعادة الاتصال';

  @override
  String get disconnect => 'قطع الاتصال';

  @override
  String get pair => 'اقتران';

  @override
  String get cancel => 'إلغاء';

  @override
  String get forget => 'حذف الاقتران';

  @override
  String get forgetConfirm => 'هل تريد حذف الاقتران المحفوظ لهذا التلفاز؟ ستحتاج إلى قبول طلب جديد على التلفاز.';

  @override
  String get pairingPrompt => 'اقبل الطلب الظاهر على التلفاز خلال دقيقتين.';

  @override
  String get deviceInfo => 'معلومات الجهاز';

  @override
  String get capabilities => 'فاحص القدرات';

  @override
  String get remote => 'جهاز التحكم';

  @override
  String get results => 'نتائج الأوامر';

  @override
  String get noResults => 'لم يتم إرسال أي أوامر بعد.';

  @override
  String get fieldModel => 'الطراز';

  @override
  String get fieldSoftware => 'البرنامج';

  @override
  String get fieldPower => 'الطاقة';

  @override
  String get fieldVolume => 'مستوى الصوت';

  @override
  String get fieldMuted => 'كتم الصوت';

  @override
  String get fieldCurrentApp => 'التطبيق الحالي';

  @override
  String get fieldCurrentInput => 'المدخل الحالي';

  @override
  String get fieldInputs => 'المداخل';

  @override
  String get fieldApps => 'التطبيقات';

  @override
  String get unknownValue => 'غير معروف';

  @override
  String get yes => 'نعم';

  @override
  String get no => 'لا';

  @override
  String get powerOff => 'إيقاف التشغيل';

  @override
  String get powerOn => 'تشغيل';

  @override
  String get volumeUp => 'صوت +';

  @override
  String get volumeDown => 'صوت −';

  @override
  String get mute => 'كتم';

  @override
  String get unmute => 'إلغاء الكتم';

  @override
  String get setVolume => 'ضبط مستوى الصوت';

  @override
  String get channelUp => 'قناة +';

  @override
  String get channelDown => 'قناة −';

  @override
  String get ok => 'موافق';

  @override
  String get back => 'رجوع';

  @override
  String get home => 'الرئيسية';

  @override
  String get play => 'تشغيل';

  @override
  String get pause => 'إيقاف مؤقت';

  @override
  String get stop => 'إيقاف';

  @override
  String get rewind => 'ترجيع';

  @override
  String get fastForward => 'تقديم سريع';

  @override
  String get switchInput => 'تبديل المدخل';

  @override
  String get launchApp => 'فتح تطبيق';

  @override
  String get textToSend => 'النص المراد إرساله';

  @override
  String get send => 'إرسال';

  @override
  String get refresh => 'تحديث الحالة';

  @override
  String get confirmTitle => 'تأكيد';

  @override
  String confirmDisruptive(String command) {
    return 'هذا الأمر يؤثر بشكل ظاهر على التلفاز (\"$command\"). هل تريد إرساله؟';
  }

  @override
  String get clearLogs => 'مسح';

  @override
  String get copyLogs => 'نسخ';

  @override
  String get logsCopied => 'تم نسخ السجلات المنقّحة';

  @override
  String get logsEmpty => 'لا توجد سجلات.';

  @override
  String get statusSupported => 'مدعوم';

  @override
  String get statusUnsupported => 'غير مدعوم';

  @override
  String get statusUnknown => 'غير معروف';

  @override
  String get statusUnavailable => 'غير متاح مؤقتًا';

  @override
  String get productTitle => 'Omnivo ريموت';

  @override
  String get connectYourTv => 'اربط التلفزيون';

  @override
  String get connectYourTvBody => 'اجعل الهاتف والتلفزيون على نفس شبكة الواي فاي.';

  @override
  String get chooseTv => 'اختر التلفزيون';

  @override
  String get searchTvs => 'ابحث عن أجهزة التلفزيون';

  @override
  String get searchingTvs => 'جارٍ البحث في الشبكة…';

  @override
  String get orEnterIp => 'أو أدخل عنوان IP للتلفزيون';

  @override
  String get ipHelp => 'في التلفزيون: الإعدادات ← الشبكة ← واي فاي ← متقدم';

  @override
  String get noTvsFound => 'لم يتم العثور على أجهزة تلفزيون تلقائيًا.';

  @override
  String get statusConnected => 'متصل';

  @override
  String get statusConnecting => 'جارٍ الاتصال…';

  @override
  String get statusNotConnected => 'غير متصل';

  @override
  String get pairTitle => 'اقترن بالتلفزيون';

  @override
  String get pairBody => 'اضغط «اقتران» ثم اختر «سماح» على شاشة التلفزيون.';

  @override
  String get pairWaiting => 'انظر إلى التلفزيون واختر «سماح»';

  @override
  String get pairDidNotComplete => 'لم يكتمل الاقتران. حاول مرة أخرى.';

  @override
  String get tryAgain => 'حاول مرة أخرى';

  @override
  String get tvUnreachable => 'تعذّر الوصول إلى التلفزيون. تأكد أنه يعمل، أو شغّله بزر التشغيل.';

  @override
  String get inputsTitle => 'المداخل';

  @override
  String get appsTitle => 'التطبيقات';

  @override
  String get keyboardTitle => 'الكتابة على التلفزيون';

  @override
  String get keyboardHint => 'النص المراد إرساله';

  @override
  String get modeButtons => 'الأزرار';

  @override
  String get modeTouchpad => 'لوحة اللمس';

  @override
  String get touchpadHint => 'اسحب للتحريك · انقر للنقر';

  @override
  String get volLabel => 'الصوت';

  @override
  String get chLabel => 'القناة';

  @override
  String get diagnosticsMenu => 'التشخيص';

  @override
  String get languageMenu => 'English';

  @override
  String get forgetTvMenu => 'انسَ هذا التلفزيون';

  @override
  String get changeTvMenu => 'تغيير التلفزيون';

  @override
  String get turningOn => 'جارٍ إرسال إشارة التشغيل إلى التلفزيون…';

  @override
  String get commandNotDelivered => 'لم يستجب التلفزيون.';

  @override
  String get navUp => 'أعلى';

  @override
  String get navDown => 'أسفل';

  @override
  String get navLeft => 'يسار';

  @override
  String get navRight => 'يمين';

  @override
  String get powerLabel => 'التشغيل';

  @override
  String get demoTv => 'تلفزيون تجريبي (محاكاة)';

  @override
  String get homeScreen => 'الشاشة الرئيسية';

  @override
  String get onTv => 'على التلفزيون';

  @override
  String get seeAll => 'عرض الكل';

  @override
  String get searchApps => 'ابحث في التطبيقات';

  @override
  String get volumeTitle => 'مستوى الصوت';

  @override
  String get favoritesTitle => 'المفضلة';

  @override
  String get favoritesHint => 'اضغط مطولاً على أي تطبيق لتثبيته هنا';

  @override
  String get sleepTimerTitle => 'مؤقت النوم';

  @override
  String get sleepTimerNote =>
      'يطفئ التلفاز عند انتهاء الوقت. أبقِ Omnivo مفتوحاً — يوقف الآيفون التطبيقات في الخلفية، لذا سيُطفأ التلفاز فور عودتك إذا انتهى الوقت.';

  @override
  String get sleepTimerOff => 'إيقاف المؤقت';

  @override
  String get sleepTimerFired => 'مؤقت النوم: تم إطفاء التلفاز';

  @override
  String sleepIn(String time) {
    return 'النوم بعد $time';
  }

  @override
  String minutesShort(int count) {
    return '$count د';
  }

  @override
  String get pinTitle => 'أدخل الرمز الظاهر على التلفاز';

  @override
  String pinBody(int length) {
    return 'اكتب الرمز المكوّن من $length خانات الظاهر على شاشة التلفاز.';
  }

  @override
  String pinInvalid(int length) {
    return 'الرمز مكوّن من $length خانات';
  }

  @override
  String get pinWrong => 'الرمز غير مطابق. تحقّق من التلفاز وحاول مرة أخرى.';

  @override
  String get pinWaiting => 'أدخل الرمز الظاهر على التلفاز';

  @override
  String get notLocalHost => 'يُسمح فقط بالعناوين على شبكتك المنزلية';

  @override
  String get noTvAtAddress => 'لم يستجب أي تلفاز مدعوم على هذا العنوان. تأكد أنه يعمل وعلى نفس شبكة Wi-Fi.';

  @override
  String get platformLabel => 'المنصة';

  @override
  String get wakeSent =>
      'أُرسلت إشارة التشغيل، لكن التلفزيون لم يستجب بعد. قد يكون ما زال قيد التشغيل، أو قد لا يدعم التشغيل من هذه الحالة.';

  @override
  String get wakeReachable =>
      'أصبح التلفزيون متاحًا على الشبكة. تحقّق من أن الشاشة تعمل، فالتلفزيون لا يستطيع الإبلاغ عن ذلك.';

  @override
  String get wakeReportedOn => 'يُفيد التلفزيون بأنه قيد التشغيل.';
}
