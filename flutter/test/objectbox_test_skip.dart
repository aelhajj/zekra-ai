// Tests that exercise ObjectBox round-trips need the native libobjectbox
// shared library on the host. Flutter Android/iOS builds bundle it via
// `objectbox_flutter_libs`, but `flutter test` on the host doesn't ship the
// library. To enable these tests locally:
//
//   bash <(curl -s https://raw.githubusercontent.com/objectbox/objectbox-dart/main/install.sh)
//
// Then flip `objectBoxLibInstalled` to `true` and re-run `flutter test`.

const bool objectBoxLibInstalled = false;

String? get objectBoxSkipReason => objectBoxLibInstalled
    ? null
    : 'Requires libobjectbox native library — see install instructions in '
        'flutter/test/objectbox_test_skip.dart';
