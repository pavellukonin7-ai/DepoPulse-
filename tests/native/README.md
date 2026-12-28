# Native acceptance

These tests operate only on disposable CI devices and synthetic schedules.
The source workflows compile the candidate and then run these tests against that
exact binary. Application source and test-source commits are recorded separately.

Android uses UIAutomator accessibility trees and actual native keyboard/file-picker/share-sheet interactions.
iPhone uses an XCUITest harness against the installed production application bundle, not widget goldens.

Earlier prebuilt-only diagnostic runs used source e6c032e; their results do not prove
the full 0.2.1 flow. The consolidated source workflows supersede those diagnostics.
This does not produce an App Store signature or a persistent Android signing key.

The local online `flutter pub get` remains disabled after automatic review rejected
an unnecessary request to cloud metadata address 169.254.169.254. The new dependency
bootstrap downloads only pub.dev archives already pinned by SHA256 in project/SDK
lockfiles, then invokes pub with --offline --enforce-lockfile inside a network-denied
namespace (Linux) or sandbox (macOS). There is no online fallback. The disposable
runners also block the cloud metadata address before build tools are invoked.
