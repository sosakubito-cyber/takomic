# Conscrypt (TLS 1.3 on Android 8/9) references optional classes.
-dontwarn org.conscrypt.**
-keep class org.conscrypt.** { *; }
# OkHttp ships its own rules; these silence optional platform references.
-dontwarn okhttp3.internal.platform.**
-dontwarn org.bouncycastle.**
-dontwarn org.openjsse.**
