// The Bluetooth plugin exposes one connection for all printer destinations.
class SerialPrintQueue {
  Future<void> _tail = Future<void>.value();
  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
