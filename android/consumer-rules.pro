# Keeps the no-arg constructors of Room databases generated inside the Klaviyo dependency tree.
#
# Room 2.6.1 and older ships "-keep class * extends androidx.room.RoomDatabase" with no
# member spec. AGP 9 sets android.r8.strictFullModeForKeepRules=true, so that rule no
# longer keeps the constructor.

# WorkManager's database. Without this, minified release builds crash at launch:
#
#   java.lang.RuntimeException: Unable to get provider androidx.startup.InitializationProvider
#   Caused by: Failed to create an instance of class androidx.work.impl.WorkDatabase
#
# WorkManager 2.9.0 (Room 2.5.0) arrives through klaviyo-android-sdk:analytics.
-keep class androidx.work.impl.WorkDatabase_Impl { <init>(); }

# Mobile Inbox's database, from klaviyo-android-sdk:inbox. Without this, minified release
# builds display inbox pushes but never store them, and the inbox stays empty:
#
#   E KlaviyoInboxRepository: Mobile Inbox failed to store a push
#   E KlaviyoInboxRepository: java.lang.NoSuchMethodException: com.klaviyo.inbox.InboxDatabase_Impl.<init> []
-keep class com.klaviyo.inbox.InboxDatabase_Impl { <init>(); }

# Remove this file once klaviyo-android-sdk carries both rules (MAGE-1199, MAGE-2005) and
# the pin is bumped.
