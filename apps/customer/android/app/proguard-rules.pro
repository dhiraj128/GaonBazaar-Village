# Flutter Engine & Play Core (deferred components)
-dontwarn com.google.android.play.core.**
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep @Keep and runtime annotations
-keepattributes *Annotation*
-keepattributes JavascriptInterface

# Razorpay Standard + Custom UI SDK
-dontwarn com.razorpay.**
-keep class com.razorpay.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keepclasseswithmembers class * {
    public void onPayment*(...);
}
-keepclasseswithmembers class * {
    public void onExternalWalletSelected(...);
}

# Google Maps & Location Play Services
-dontwarn com.google.android.gms.**
-keep class com.google.android.gms.maps.** { *; }
-keep class com.google.android.gms.location.** { *; }
-keepclassmembers class * extends java.lang.Enum {
    <fields>;
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
