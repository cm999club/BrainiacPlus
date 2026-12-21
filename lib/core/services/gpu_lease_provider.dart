import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'gpu_lease.dart';

/// The one [GpuLease] of the app. Overridable, so a test's pause does not
/// reach another test.
final gpuLeaseProvider = Provider<GpuLease>((ref) => GpuLease.instance);
