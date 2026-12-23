import 'error.dart';

sealed class AppResult<T> {
  const AppResult();
}

final class AppOk<T> extends AppResult<T> {
  const AppOk(this.value);
  final T value;
}

final class AppErr<T> extends AppResult<T> {
  const AppErr(this.error);
  final AppError error;
}

extension AppResultX<T> on AppResult<T> {
  bool get isOk => this is AppOk<T>;
  bool get isErr => this is AppErr<T>;

  T get value => (this as AppOk<T>).value;
  AppError get error => (this as AppErr<T>).error;

  R fold<R>(R Function(T) onOk, R Function(AppError) onErr) => switch (this) {
    AppOk(:final value) => onOk(value),
    AppErr(:final error) => onErr(error),
  };
}
