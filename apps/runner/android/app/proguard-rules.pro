# Flutter Engine & Play Core (deferred components)
-dontwarn com.google.android.play.core.**
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

-keepattributes *Annotation*

# MLKit Barcode Scanner + Barhopper (mobile_scanner)
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_barcode.* { *; }
-keep class com.google.android.libraries.barhopper.* { *; }
-keep class com.google.photos.* { *; }

# Location Play Services
-dontwarn com.google.android.gms.**
-keep class com.google.android.gms.location.** { *; }

-keepclassmembers class * extends java.lang.Enum {
    <fields>;
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
