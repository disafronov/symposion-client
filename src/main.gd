extends Control

## Main scene entry point. It wires the browser bridge, HTTP transport, app
## state, mobile UI and polling timer together.

const POLL_INTERVAL_SECONDS := 2.0

var app: SymposionApp
var ui: ClientUI
var _timer: Timer


func _ready() -> void:
	var bridge: BrowserBridge
	if OS.has_feature("web"):
		bridge = load("res://src/web_bridge.gd").new()
	else:
		bridge = BrowserBridge.new()
	var transport := HttpRequestTransport.new()
	transport.name = "Transport"
	add_child(transport)
	app = SymposionApp.new(bridge, transport)
	var qr_provider := QrProvider.new(bridge)
	ui = ClientUI.new()
	ui.name = "ClientUI"
	add_child(ui)
	ui.bind(app, qr_provider)
	_timer = Timer.new()
	_timer.name = "PollTimer"
	_timer.wait_time = POLL_INTERVAL_SECONDS
	_timer.autostart = true
	_timer.timeout.connect(_on_poll_timer_timeout)
	add_child(_timer)
	await app.start()


func _on_poll_timer_timeout() -> void:
	if app == null:
		return
	if app.bridge.consume_path_change():
		await app.resolve_route()
		return
	await app.poll()
