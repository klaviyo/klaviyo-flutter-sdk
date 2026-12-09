# Keeps the no-arg constructor of WorkManager's generated Room database.
#
# Room 2.6.1 and older ships "-keep class * extends androidx.room.RoomDatabase" with no
# member spec. AGP 9 sets android.r8.strictFullModeForKeepRules=true, so that rule no
# longer keeps the constructor, and minified release builds crash at launch:
#
#   java.lang.RuntimeException: Unable to get provider androidx.startup.InitializationProvider
#   Caused by: Failed to create an instance of class androidx.work.impl.WorkDatabase
#
# WorkManager 2.9.0 (Room 2.5.0) arrives through klaviyo-android-sdk:analytics. Remove this
# file once klaviyo-android-sdk carries the rule (MAGE-1199) and the pin is bumped.
-keep class androidx.work.impl.WorkDatabase_Impl { <init>(); }
