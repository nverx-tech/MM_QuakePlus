# Myanmar Earthquake Tracker

A Flutter app that shows recent earthquakes around Myanmar using free earthquake data from EMSC (with USGS as a backup).
It displays "You are safe" when there has been no quake in the last 5 minutes, and
a shaking "Are you OK?" alert when there has. Data refreshes every minute.

## Deploy to Vercel (no Flutter install needed)

1. Push this folder to a new GitHub repository.
2. On vercel.com: **Add New → Project → Import** that repository.
3. Leave the settings as they are (`vercel.json` already tells Vercel what to do) and click **Deploy**.

The first build takes about 3–5 minutes because Vercel downloads Flutter.

## Or deploy from your own computer (if you have Flutter)

    flutter build web --release
    npx vercel deploy build/web --prod

## Run locally

    flutter create .        # adds android/ios folders; does not overwrite lib/main.dart
    flutter pub get
    flutter run -d chrome

For Android, add this to `android/app/src/main/AndroidManifest.xml`:

    <uses-permission android:name="android.permission.INTERNET"/>

## Testing the alert

Real quakes rarely happen during a test, so tap the flask icon in the top bar to
simulate one. "I'm OK" dismisses it.

## Settings

All in the top of `lib/main.dart`: the data sources, the Myanmar bounding box,
the 5-minute alert window and the refresh interval.
