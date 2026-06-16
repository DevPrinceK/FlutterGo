# counter_app

Demo Flutter app used to verify FlutterGo runtime loading and hot reload.

The app intentionally includes:

- a visible title that can be edited during the demo;
- a counter for state-preservation checks;
- a text asset loaded from the downloaded Flutter asset bundle.

Run it through FlutterGo:

```bash
cd examples/counter_app
fluttergo start
```

After connecting from the Android host, edit `lib/main.dart`. The title should
update while the counter value remains unchanged.
