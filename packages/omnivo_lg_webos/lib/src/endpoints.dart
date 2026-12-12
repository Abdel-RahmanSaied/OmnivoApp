/// SSAP endpoint URIs used by Omnivo.
///
/// Endpoint names cross-checked against aiowebostv 2.0.1 (Apache-2.0,
/// aiowebostv/endpoints.py). Physical verification status for each one is
/// tracked in docs/engineering/LG-WEBOS-PROTOCOL.md.
abstract final class Endpoints {
  static const getServiceList = 'api/getServiceList';
  static const getSystemInfo = 'system/getSystemInfo';
  static const getSoftwareInfo = 'com.webos.service.update/getCurrentSWInformation';
  static const getConnectionInfo = 'com.webos.service.connectionmanager/getinfo';
  static const getPowerState = 'com.webos.service.tvpower/power/getPowerState';

  static const getVolume = 'audio/getVolume';
  static const volumeUp = 'audio/volumeUp';
  static const volumeDown = 'audio/volumeDown';
  static const setVolume = 'audio/setVolume';
  static const setMute = 'audio/setMute';

  static const channelUp = 'tv/channelUp';
  static const channelDown = 'tv/channelDown';
  static const getExternalInputList = 'tv/getExternalInputList';
  static const switchInput = 'tv/switchInput';

  static const mediaPlay = 'media.controls/play';
  static const mediaPause = 'media.controls/pause';
  static const mediaStop = 'media.controls/stop';
  static const mediaRewind = 'media.controls/rewind';
  static const mediaFastForward = 'media.controls/fastForward';

  static const getForegroundAppInfo = 'com.webos.applicationManager/getForegroundAppInfo';
  static const listLaunchPoints = 'com.webos.applicationManager/listLaunchPoints';
  static const launch = 'system.launcher/launch';

  static const insertText = 'com.webos.service.ime/insertText';
  static const sendEnterKey = 'com.webos.service.ime/sendEnterKey';
  static const deleteCharacters = 'com.webos.service.ime/deleteCharacters';
  static const registerRemoteKeyboard = 'com.webos.service.ime/registerRemoteKeyboard';

  static const turnOff = 'system/turnOff';
  static const getPointerInputSocket = 'com.webos.service.networkinput/getPointerInputSocket';
}
