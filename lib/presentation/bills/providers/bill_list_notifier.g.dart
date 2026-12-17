// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'bill_list_notifier.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(DeletedBillListNotifier)
const deletedBillListProvider = DeletedBillListNotifierProvider._();

final class DeletedBillListNotifierProvider
    extends $AsyncNotifierProvider<DeletedBillListNotifier, List<DeletedBill>> {
  const DeletedBillListNotifierProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'deletedBillListProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$deletedBillListNotifierHash();

  @$internal
  @override
  DeletedBillListNotifier create() => DeletedBillListNotifier();
}

String _$deletedBillListNotifierHash() =>
    r'e6e419a1c921518b3f5fe2ab9b3486e4c7f8f5f6';

abstract class _$DeletedBillListNotifier
    extends $AsyncNotifier<List<DeletedBill>> {
  FutureOr<List<DeletedBill>> build();
  @$mustCallSuper
  @override
  void runBuild() {
    final created = build();
    final ref =
        this.ref as $Ref<AsyncValue<List<DeletedBill>>, List<DeletedBill>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<DeletedBill>>, List<DeletedBill>>,
              AsyncValue<List<DeletedBill>>,
              Object?,
              Object?
            >;
    element.handleValue(ref, created);
  }
}
