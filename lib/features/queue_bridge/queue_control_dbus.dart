/// The `com.navivibe.Control` D-Bus object, on the app's own connection and
/// name (the MPRIS plugin keeps its connection to itself). Untested on Linux.
library;

import 'dart:async';

import 'package:dbus/dbus.dart';

import 'queue_commands.dart';

const String kControlName = 'com.navivibe.Control';
const String kControlPath = '/com/navivibe/Control';
const String kControlInterface = 'com.navivibe.Control';

class QueueControlObject extends DBusObject {
  QueueControlObject(this.onCommand) : super(DBusObjectPath(kControlPath));

  final Future<void> Function(QueueCommand command) onCommand;

  @override
  List<DBusIntrospectInterface> introspect() {
    DBusIntrospectArgument int32(String name) =>
        DBusIntrospectArgument(DBusSignature('i'), DBusArgumentDirection.in_, name: name);
    return [
      DBusIntrospectInterface(kControlInterface, methods: [
        DBusIntrospectMethod('GoToIndex', args: [int32('i')]),
        DBusIntrospectMethod('RemoveAt', args: [int32('i')]),
        DBusIntrospectMethod('Move', args: [int32('from'), int32('to')]),
      ]),
    ];
  }

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall methodCall) async {
    if (methodCall.interface != null && methodCall.interface != kControlInterface) {
      return DBusMethodErrorResponse.unknownInterface();
    }
    if (!const {'GoToIndex', 'RemoveAt', 'Move'}.contains(methodCall.name)) {
      return DBusMethodErrorResponse.unknownMethod();
    }
    final command = parseQueueCall(methodCall.name, methodCall.values);
    if (command == null) return DBusMethodErrorResponse.invalidArgs();
    // Answer at once; the player works in its own time.
    unawaited(onCommand(command));
    return DBusMethodSuccessResponse([]);
  }
}

/// Takes the control name. Null when another instance has it or there is no
/// session bus; one line says so and the queue file is still written.
Future<DBusClient?> serveQueueControl(
  Future<void> Function(QueueCommand command) onCommand, {
  required void Function(String) log,
  DBusClient Function() connect = DBusClient.session,
}) async {
  DBusClient? client;
  try {
    client = connect();
    await client.registerObject(QueueControlObject(onCommand));
    final reply = await client.requestName(kControlName, flags: {DBusRequestNameFlag.doNotQueue});
    if (reply == DBusRequestNameReply.primaryOwner) return client;
    log('[QueueBridge] $kControlName is taken (another NaviVibe?): controls are off');
  } catch (e) {
    log('[QueueBridge] no D-Bus controls (${e.runtimeType})');
  }
  await client?.close();
  return null;
}
