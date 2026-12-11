-keep class com.anyplan75.phonecam.** { *; }
-keep class com.anyplan75.phonecam.NdiNative { *; }
-keepclassmembers class com.anyplan75.phonecam.NdiNative {
    native <methods>;
}
-dontwarn javax.annotation.**
