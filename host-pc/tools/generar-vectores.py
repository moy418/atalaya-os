#!/usr/bin/env python3
"""Genera tests/vectores/protocolo-v1.json: ejemplos fijos del protocolo, byte por byte.

Es el contrato ejecutable entre la PC (Python), la Mac y el iPhone (Swift) y la tele (Java): cada implementación
debe reproducir estos bytes en sus pruebas. Las llaves de aquí son de PRUEBA (bytes fijos), nunca reales.
Solo se regenera si el protocolo cambia a propósito; entonces se actualizan las tres implementaciones.
"""
import json
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey  # noqa: E402

from atalaya_host import crypto, household  # noqa: E402
from atalaya_host import protocol as P  # noqa: E402
from atalaya_host.audio import AudioPacket  # noqa: E402
from atalaya_host.video import VideoPacket  # noqa: E402

RAW = serialization.Encoding.Raw
pub = lambda k: k.public_key().public_bytes(RAW, serialization.PublicFormat.Raw)  # noqa: E731
h = bytes.hex

c_eph = X25519PrivateKey.from_private_bytes(bytes([0x01] * 32))
s_eph = X25519PrivateKey.from_private_bytes(bytes([0x02] * 32))
c_id = Ed25519PrivateKey.from_private_bytes(bytes([0x03] * 32))
s_id = Ed25519PrivateKey.from_private_bytes(bytes([0x04] * 32))
tr = crypto.transcript(pub(c_eph), pub(s_eph), pub(c_id), pub(s_id))
shared = c_eph.exchange(s_eph.public_key())
c2s, s2c = crypto.derive_keys(shared, tr, None)
c2s_code, s2c_code = crypto.derive_keys(shared, tr, "123456")
ch = crypto.SecureChannel(send_key=c2s, receive_key=s2c)
input_json = P.encode_input(P.InputEvent("key", code=0, down=True, modifiers=8))
sealed0 = ch.seal(P.MessageType.INPUT, input_json)
sealed1 = ch.seal(P.MessageType.PING, b"")
hkey = bytes(range(32))

hello = P.Hello(1, "Prueba", pub(c_eph), pub(c_id), 2360, 1640, 60, ["h264", "hevc"], 2.0, ["opus"], "tablet",
                household.hello_proof(hkey, pub(c_eph), pub(c_id)))

V = {
    "_leeme": "Vectores del protocolo v1 (docs/protocolo.md). Generados con tools/generar-vectores.py. "
              "Llaves de PRUEBA, nunca reales. Todo en hex salvo los JSON.",
    "tipos": {t.name: int(t) for t in P.MessageType},
    "marco": {"tipo": int(P.MessageType.PING), "carga_hex": "abcd",
              "bytes_hex": h(P.encode_frame(P.MessageType.PING, b"\xab\xcd"))},
    "saludo": {
        "privadas_de_prueba": {"efimera_visor": "01"*32, "efimera_host": "02"*32,
                               "identidad_visor": "03"*32, "identidad_host": "04"*32},
        "efimera_visor_pub": h(pub(c_eph)), "efimera_host_pub": h(pub(s_eph)),
        "identidad_visor_pub": h(pub(c_id)), "identidad_host_pub": h(pub(s_id)),
        "transcript": h(tr),
        "secreto_x25519": h(shared),
        "firma_host_del_transcript": h(s_id.sign(tr)),
        "llave_c2s": h(c2s), "llave_s2c": h(s2c),
        "con_codigo_123456": {"llave_c2s": h(c2s_code), "llave_s2c": h(s2c_code)},
    },
    "cifrado": {
        "nota": "SecureChannel del visor (envía con c2s). Nonce = 4 ceros + contador u64 BE; AAD = byte de tipo.",
        "mensajes": [
            {"contador": 0, "tipo": int(P.MessageType.INPUT), "claro": input_json.decode(), "sellado_hex": h(sealed0)},
            {"contador": 1, "tipo": int(P.MessageType.PING), "claro": "", "sellado_hex": h(sealed1)},
        ],
    },
    "hello_json": json.loads(hello.encode()),
    "input_json": {
        "pointerMove": {"pointerMove": {"x": 0.5, "y": 0.25}},
        "pointerButton": {"pointerButton": {"x": 0.5, "y": 0.25, "button": "left", "down": True, "clickCount": 2}},
        "scroll": {"scroll": {"x": 0.5, "y": 0.5, "dx": 0.0, "dy": -3.0}},
        "key": {"key": {"code": 0, "down": True, "modifiers": 8}},
        "text": {"text": {"_0": "¡hola ñ!"}},
    },
    "video_packet": {"keyframe": True, "pts_micros": 1234567, "parametros_hex": ["6742", "68ce"],
                     "muestra_hex": "0000000165",
                     "bytes_hex": h(VideoPacket(True, 1234567, [b"\x67\x42", b"\x68\xce"], b"\x00\x00\x00\x01\x65").encode())},
    "audio_packet": {"flags": 0, "seq": 7, "pts_micros": 1234567, "opus_hex": "fcff",
                     "bytes_hex": h(AudioPacket(0, 7, 1234567, b"\xfc\xff").encode())},
    "llave_de_la_casa": {"llave_hex": h(hkey), "efimera_hex": "11"*32, "identidad_hex": "22"*32,
                         "prueba_hello_hex": h(household.hello_proof(hkey, b"\x11"*32, b"\x22"*32)),
                         "deck_ts": 1764400000, "deck_header": household.deck_proof(hkey, 1764400000)},
    "system_actions": sorted(P.SYSTEM_ACTIONS),
}
out = Path(__file__).resolve().parents[1] / "tests/vectores/protocolo-v1.json"
out.write_text(json.dumps(V, ensure_ascii=False, indent=2) + "\n", "utf-8")
print("escrito", out)
