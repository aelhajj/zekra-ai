import 'dart:io';

import 'package:objectbox/objectbox.dart';
import 'package:zekra/data/zekra_store.dart';
import 'package:zekra/objectbox.g.dart';

/// Opens a fresh ObjectBox store in a temp directory. Caller must close the
/// returned [_TestStoreHandle.store] and delete [_TestStoreHandle.directory]
/// in tearDown to keep test isolation.
TestStoreHandle newTestStore() {
  final dir = Directory.systemTemp.createTempSync('zekra_test_');
  final store = Store(getObjectBoxModel(), directory: dir.path);
  return TestStoreHandle(store: store, directory: dir);
}

class TestStoreHandle {
  final Store store;
  final Directory directory;
  late final ZekraStore zekra = ZekraStore(store);

  TestStoreHandle({required this.store, required this.directory});

  void dispose() {
    store.close();
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
  }
}
