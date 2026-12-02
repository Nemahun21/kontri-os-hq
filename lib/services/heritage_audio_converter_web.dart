import 'dart:js_interop';
import 'dart:typed_data';

@JS('kontriosConvertAudioToMp3')
external JSPromise<JSUint8Array> _convert(JSUint8Array source);

Future<Uint8List> convertHeritageAudioToMp3(Uint8List bytes) async {
  try {
    final result = await _convert(bytes.toJS).toDart;
    return Uint8List.fromList(result.toDart);
  } catch (error) {
    throw FormatException('MP3 conversion failed. Check that the local encoder is installed and that Chrome can decode the recording. $error');
  }
}
