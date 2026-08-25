# Add project specific ProGuard rules here.

# Keep JNI methods
-keepclasseswithmembernames class * {
    native <methods>;
}

# Keep LlamaBridge
-keep class com.master.darkidol.LlamaBridge { *; }
-keep class com.master.darkidol.LlamaBridge$* { *; }

# Keep Kotlin coroutines
-keepclassmembernames class kotlinx.** {
    volatile <fields>;
}
