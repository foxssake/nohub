extends SceneTree

var _server := TCPServer.new()
var _server_reactor: TrimsockTCPServerReactor
var _peer := StreamPeerTCP.new()
var _client: NohubClient
var _passed := 0
var _failed := 0
var _completed := 0

func _initialize() -> void:
	call_deferred("_run")

func _check(condition: bool, label: String) -> void:
	if condition:
		_passed += 1
		print("PASS ", label)
	else:
		_failed += 1
		printerr("FAIL ", label)

func _run() -> void:
	if _server.listen(0, "127.0.0.1") != OK:
		printerr("Unable to start loopback test server")
		quit(2)
		return
	_server_reactor = TrimsockTCPServerReactor.new(_server)
	for name in ["lobby/join", "lobby/create", "lobby/get", "lobby/list", "session/set-game"]:
		_server_reactor.on(name, _respond)
	var err := _peer.connect_to_host("127.0.0.1", _server.get_local_port())
	if err != OK:
		printerr("Unable to connect loopback client: ", err)
		quit(2)
		return
	var deadline := Time.get_ticks_msec() + 3000
	while _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED and Time.get_ticks_msec() < deadline:
		_peer.poll()
		_server_reactor.poll()
		await process_frame
	if _peer.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		printerr("Loopback connection timed out")
		quit(2)
		return
	_client = NohubClient.new(_peer)
	_test_join_success()
	_test_join_error("missing", "UnknownLobby", "Lobby does not exist")
	_test_join_error("locked", "LobbyLocked", "Lobby is locked")
	_test_join_error("fallback", "MalformedResponse", "")
	_test_create_error()
	_test_list_error()
	_test_bool_error()
	var expected_calls := 7
	deadline = Time.get_ticks_msec() + 2000
	while _completed < expected_calls and Time.get_ticks_msec() < deadline:
		_server_reactor.poll()
		_client.poll()
		await process_frame
	_check(_completed == expected_calls, "all API calls completed (actual %s)" % _completed)
	_peer.disconnect_from_host()
	_server_reactor.poll()
	_server.stop()
	print("TOTAL passed=", _passed, " failed=", _failed)
	quit(0 if _failed == 0 else 1)

func _respond(command: TrimsockCommand, exchange: TrimsockExchange) -> void:
	if command.name == "lobby/join" and command.params[0] == "available":
		exchange.reply(TrimsockCommand.simple("").with_params(["127.0.0.1:12345"]))
	elif command.name == "lobby/join" and command.params[0] == "locked":
		exchange.fail(TrimsockCommand.simple("").with_params(["LobbyLocked", "Lobby is locked"]))
	elif command.name == "lobby/join" and command.params[0] == "fallback":
		exchange.send_and_close(TrimsockCommand.error_response("MalformedResponse", exchange.id()))
	else:
		exchange.fail(TrimsockCommand.simple("").with_params(["UnknownLobby", "Lobby does not exist"]))

func _test_join_success() -> void:
	var result := await _client.join_lobby("available")
	_check(result is NohubResult.Address and result.is_success() and result.value() == "127.0.0.1:12345", "successful join address retained")
	_completed += 1

func _check_error(result: NohubResult, name: String, message: String, label: String) -> void:
	_check(result != null and not result.is_success(), label + " failed result")
	if result != null:
		_check(result.error() != null and result.error().name == name and result.error().message == message, label + " error name and message")

func _test_join_error(id: String, name: String, message: String) -> void:
	var result := await _client.join_lobby(id)
	_check(result is NohubResult.Address and result.value() == "", "join " + id + " returns typed empty address")
	_check_error(result, name, message, "join " + id)
	_completed += 1

func _test_create_error() -> void:
	var result := await _client.create_lobby("127.0.0.1:12345")
	_check(result is NohubResult.Lobby and result.value() == null, "create returns typed empty lobby")
	_check_error(result, "UnknownLobby", "Lobby does not exist", "create")
	_completed += 1

func _test_list_error() -> void:
	var result := await _client.list_lobbies()
	_check(result is NohubResult.LobbyList and result.value().is_empty(), "list returns typed empty lobbies")
	_check_error(result, "UnknownLobby", "Lobby does not exist", "list")
	_completed += 1

func _test_bool_error() -> void:
	var result := await _client.set_game("missing")
	_check_error(result, "UnknownLobby", "Lobby does not exist", "ordinary bool result")
	_completed += 1
