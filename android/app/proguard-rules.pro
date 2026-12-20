# Keep Void Space native classes, widgets, and services
-keep class com.tw1st.void_space.** { *; }

# Keep youtubedl-android & Jackson / Apache Commons / OkHttp / Python / FFmpeg reflection
-keep class com.yausername.** { *; }
-keep class com.fasterxml.jackson.** { *; }
-keep class org.apache.commons.** { *; }
-keep class okhttp3.** { *; }
-keep class okio.** { *; }
-keep class kotlin.Metadata { *; }
-dontwarn com.yausername.**
-dontwarn com.fasterxml.jackson.**
-dontwarn org.apache.commons.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn org.codehaus.mojo.**

# Keep PDFBox Android
-keep class com.tom_roush.pdfbox.** { *; }
-keep class com.tom_roush.fontbox.** { *; }
-dontwarn com.tom_roush.**
-dontwarn org.bouncycastle.**

# Keep Biometric & Media
-keep class androidx.biometric.** { *; }
-keep class androidx.media.** { *; }
-dontwarn javax.xml.**
-dontwarn java.awt.**
