class_name QrProvider
extends RefCounted

## Turns invite links into textures through the browser integration boundary.
## WebBrowserBridge uses the vendored QR encoder; tests inject a fake bridge.

var _bridge: BrowserBridge
var _cache: Dictionary = {}


func _init(bridge: BrowserBridge) -> void:
	_bridge = bridge


func texture_for(text: String) -> Texture2D:
	if text == "":
		return null
	if _cache.has(text):
		var cached: Variant = _cache[text]
		return cached as Texture2D
	var texture := _texture_from_data_url(_bridge.qr_data_url(text))
	_cache[text] = texture
	return texture


static func _texture_from_data_url(data_url: String) -> Texture2D:
	var comma_index := data_url.find(",")
	if comma_index < 0:
		return null
	var bytes := Marshalls.base64_to_raw(data_url.substr(comma_index + 1))
	if bytes.size() < 8 or bytes.slice(0, 8) != PackedByteArray([137, 80, 78, 71, 13, 10, 26, 10]):
		return null
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK:
		return null
	return ImageTexture.create_from_image(image)
