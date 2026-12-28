# Native acceptance

These tests operate only on disposable CI devices and synthetic schedules.
They exercise the already-built APK and iPhone Simulator app from source commit
`e6c032e987c737e7f6e086635f9e3e7aa0025670`; no Flutter/Dart package resolver is invoked.
Application source and test-source commits are recorded separately.

Android uses UIAutomator accessibility trees and actual native keyboard/file-picker/share-sheet interactions.
iPhone uses an XCUITest harness against the installed production application bundle, not widget goldens.

The original builds are pinned by run ID and source commit. Artifacts expire on 2027-01-10;
future runs must intentionally pin a newly verified build rather than silently testing another binary.
This does not produce an App Store signature or a persistent Android signing key.

The local online `flutter pub get` remains disabled after automatic review rejected
an unnecessary request to cloud metadata address 169.254.169.254. Native acceptance
does not repeat that command locally or on a remote runner. The Android disposable
runner explicitly rejects outgoing traffic to the metadata address.
