// The Brand page on a real Windows (the windows-build workflow): the page itself, the
// .zip it exports, and what the phone reads and changes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../core/brand_hub/brand_zip_test.dart' as zip;
import '../features/dashboard/brand/project_brand_panel_test.dart' as page;
import '../features/devices/phone_brand_api_test.dart' as phone;

void main() => group('the brand on Windows', () {
  zip.main();
  page.main();
  phone.main();
}, skip: !Platform.isWindows ? 'only on Windows' : false);
