import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from atalaya_viewer.keys import (MOD_COMMAND, MOD_CONTROL, MOD_OPTION, MOD_SHIFT, mac_code, modifiers,  # noqa: E402
                                 wants_text)
from atalaya_viewer.store import Store, SavedHost, parse_address  # noqa: E402
from atalaya_viewer.app import is_mac_host  # noqa: E402


def test_letters_and_navigation_map_to_mac_codes():
    assert mac_code(4, False) == 0      # A
    assert mac_code(29, False) == 6     # Z
    assert mac_code(40, False) == 36    # Enter
    assert mac_code(80, False) == 123   # Left
    assert mac_code(100, False) == 10   # ISO key next to left Shift (Spanish keyboards)


def test_ctrl_means_command_when_controlling_a_mac():
    assert modifiers(ctrl=True, shift=False, alt=False, gui=False, ctrl_as_command=True) == MOD_COMMAND
    assert modifiers(ctrl=True, shift=True, alt=False, gui=False, ctrl_as_command=False) == MOD_CONTROL | MOD_SHIFT
    assert modifiers(ctrl=False, shift=False, alt=True, gui=True, ctrl_as_command=True) == MOD_OPTION | MOD_CONTROL
    assert mac_code(224, True) == 55 and mac_code(227, True) == 59   # the Ctrl and Win keys swap too
    assert mac_code(224, False) == 59


def test_printable_keys_travel_as_text_and_shortcuts_as_keys():
    assert wants_text(4, "a", ctrl=False, alt=False, gui=False)
    assert wants_text(31, "@", ctrl=True, alt=True, gui=False)        # AltGr+2 on Spanish layouts
    assert not wants_text(6, "c", ctrl=True, alt=False, gui=False)    # Ctrl+C is a shortcut
    assert not wants_text(40, "\r", ctrl=False, alt=False, gui=False) # Enter is a key
    assert not wants_text(225, "", ctrl=False, alt=False, gui=False)  # Shift alone


def test_parse_address():
    assert parse_address("192.168.1.20") == ("192.168.1.20", 47700)
    assert parse_address("my-pc.local:47710") == ("my-pc.local", 47710)
    assert parse_address("[fd7a::1]:47701") == ("fd7a::1", 47701)
    assert parse_address("not an address") is None
    assert parse_address("pc:99999") is None


def test_store_round_trip(tmp_path):
    s = Store(tmp_path)
    s.save_host(SavedHost("Office", "100.101.102.103", 47700))
    s.save_host(SavedHost("Office", "100.101.102.103", 47700))
    assert len(s.saved_hosts()) == 1
    s.pin("id-1", "abc")
    assert s.pinned("id-1") == "abc"
    s.forget_pin("id-1")
    assert s.pinned("id-1") is None


def test_host_platform_from_name():
    assert not is_mac_host("gaming-pc (Windows)")
    assert not is_mac_host("moy (Linux)")
    assert is_mac_host("Studio Mac")
