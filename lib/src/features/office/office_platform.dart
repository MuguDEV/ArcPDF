import 'package:flutter/services.dart';

const officeChannel = MethodChannel('com.arcpdf.app/libreoffice');
int _serial = 0;

String newOfficeTicket() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_serial++}';

Future<void> cancelOfficeRequest(String ticket) => _control('cancel', ticket);
Future<void> discardOfficeOutput(String path) => _control('discard', path);

Future<void> _control(String method, String value) async {
  try {
    await officeChannel.invokeMethod<void>(method, value);
  } on PlatformException {
    // The worker expires abandoned output if it has already stopped.
  } on MissingPluginException {
    // The activity may have already detached this channel.
  }
}
