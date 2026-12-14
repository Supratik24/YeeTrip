# Flutter and Android R8 / ProGuard rules for YeeTrip

# Preserve generic signatures, annotations, and nested classes required by R8 full mode
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,Exceptions

# Flutter engine & native embedding
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# YeeTrip Android app entrypoints, home widget, and notification listener
-keep class com.yeetrip.yeetrip.** { *; }

# ML Kit Text Recognition (Latin + Devanagari) and Barcode Scanning (mobile_scanner)
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_text_common.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_common.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.** { *; }
-keep class com.google.android.libraries.barhopper.** { *; }

# ML Kit Text Recognition optional unbundled language recognizers
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.android.gms.internal.mlkit_vision_text_chinese.**
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.japanese.JapaneseTextRecognizerOptions
-dontwarn com.google.mlkit.vision.text.korean.**
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions$Builder
-dontwarn com.google.mlkit.vision.text.korean.KoreanTextRecognizerOptions

# flutter_local_notifications (Scheduled receivers + Gson TypeToken / RuntimeTypeAdapterFactory)
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-keep class com.google.gson.reflect.TypeToken { *; }
-keep class * extends com.google.gson.reflect.TypeToken
-keepclassmembers class * {
    @com.google.gson.annotations.SerializedName <fields>;
}

# google_sign_in_android (Credential Manager + Google ID + Play Services Auth)
-keep class androidx.credentials.** { *; }
-keep class com.google.android.libraries.identity.googleid.** { *; }

# Firebase (firebase_core, firebase_ai, firebase_app_check, firebase_auth) & Play Integrity
-keep class com.google.firebase.** { *; }
-keep class com.google.android.play.core.integrity.** { *; }

# Package jni / sqlite3 / drift native bindings & enums
-keepclassmembers class * extends java.lang.Enum {
    <fields>;
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Compile-time / optional annotations often missing at runtime under R8 full mode
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn org.checkerframework.**
-dontwarn org.jspecify.annotations.**

# Flutter's optional Play Store deferred-components support references Play
# Core split-install classes that this app does not ship (no deferred components).
-dontwarn com.google.android.play.core.splitcompat.**
-dontwarn com.google.android.play.core.splitinstall.**
-dontwarn com.google.android.play.core.tasks.**
