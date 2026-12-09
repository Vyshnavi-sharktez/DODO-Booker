import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart' show kIsWeb;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) return web;
    throw UnsupportedError(
      'Admin panel only supports web.',
    );
  }

  static const FirebaseOptions web = FirebaseOptions(
    apiKey: 'AIzaSyCGxhLmjSHncmcEvMp-2szW6W6uXtnuTXM',
    appId: '1:795213604872:web:d9979cdcfc3652019649bd',
    messagingSenderId: '795213604872',
    projectId: 'dodonov23-a5791',
    authDomain: 'dodonov23-a5791.firebaseapp.com',
    storageBucket: 'dodonov23-a5791.appspot.com',
    measurementId: 'G-16TCLQS2WP',
  );
}
