"""Regressions for the native terminal decoder and real page changes."""
import codecs
import importlib.util
import os
from pathlib import Path
import threading
import unittest
from unittest.mock import Mock, patch

import pyte

spec = importlib.util.spec_from_file_location("sd300_pty", Path(__file__).with_name("qualify-tui-pty.py"))
pty = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pty)


class PageTests(unittest.TestCase):
    def setUp(self):
        self.term = pty.Terminal.__new__(pty.Terminal)
        self.term.screen = pty.InteractiveScreen(lambda reply: None)
        self.term.stream = pyte.Stream(self.term.screen)
        self.term.lock = threading.Condition()
        self.term.reader_error = None
        self.term.characters_received = 0
        self.term.decode_cpu_ns = 0
        self.term.actions = []
        self.term.write = Mock()

    def feed(self, chunk):
        with self.term.lock:
            self.term.stream.feed(chunk)
            self.term.characters_received += len(chunk)
            self.term.lock.notify_all()

    def test_matches_pyte_across_styles_insert_wrap_unicode_and_resize(self):
        reference = pyte.Screen(80, 24)
        stream = pyte.Stream(reference)
        for chunk in (
            "abc", "\x1b[1;31;44mabc", "\x1b[0mabc", "\x1b[38;5;84m┌───┐",
            "\x1b[2;78Hxyz", "wrap", "\x1b[?7l\x1b[3;79Hxxx", "\x1b[?7h",
            "\x1b[4;2Hinsert", "\x1b[4h\x1b[4;3H!", "\x1b[4l",
            "\x1b[5;1Hcafé", "e\u0301", "\u0300", "wide 界", "😺",
            "\x1b(0lqqk\x1b(B", "\x1b[7m selection ", "\x1b[0m",
            (40, 140), "\x1b[40;140HX", "Y", "\x1b[2K", (24, 80),
            "\x1b[2J", "\x1b[H╭ Overview " + "─" * 68 + "╮",
        ):
            with self.subTest(chunk=chunk):
                screen = self.term.screen
                if isinstance(chunk, tuple):
                    for target in (reference, screen):
                        target.resize(lines=chunk[0], columns=chunk[1])
                else:
                    stream.feed(chunk)
                    self.feed(chunk)
                self.assertEqual(reference.buffer, screen.buffer)
                self.assertEqual(reference.dirty, screen.dirty)
                self.assertEqual(reference.cursor.attrs, screen.cursor.attrs)
                self.assertEqual((reference.cursor.x, reference.cursor.y),
                                 (screen.cursor.x, screen.cursor.y))

    def test_reused_cells_keep_attributes_and_stay_bounded(self):
        screen = self.term.screen
        screen._cell.cache_clear()
        self.feed("A\x1b[1mA\x1b[0mA")
        self.assertFalse(screen.buffer[0][0].bold)
        self.assertTrue(screen.buffer[0][1].bold)
        self.assertIs(screen.buffer[0][0], screen.buffer[0][2])
        for style in range(256):
            self.feed(f"\x1b[38;5;{style}m0123456789")
        info = screen._cell.cache_info()
        self.assertEqual(info.maxsize, 2048)
        self.assertEqual(info.currsize, info.maxsize)
        screen._cell.cache_clear()

    def test_check_exact_title_and_right_edge(self):
        for left, line, right in [("╭", "─", "╮"), ("+", "-", "+")]:
            for width, height in ((80, 24), (140, 40)):
                self.term.screen.resize(lines=height, columns=width)
                for label in pty.SECTIONS:
                    self.feed("\x1b[3;1H\x1b[2K" + left + " " + label + " " + line * (width-len(label)-4))
                    self.assertFalse(self.term.screen.shows_section(label))
                    self.feed(right)
                    self.assertTrue(self.term.screen.shows_section(label))
                    self.assertFalse(self.term.screen.shows_section(label[:-1]))
                self.term.screen.resize(lines=height, columns=width + 1)
                self.assertFalse(self.term.screen.shows_section("Drivers"))

    def test_help_requires_both_edges_and_close_finishes_erasing(self):
        self.term.screen.resize(lines=40, columns=140)
        self.feed("\x1b[4;1HKeybindings")
        self.assertTrue(self.term.screen.help_matches(False))
        self.assertFalse(self.term.screen.help_matches(True))
        for left, right, lower, other in (("╭", "╮", "╰", "╯"), ("+", "+", "+", "+")):
            self.feed("\x1b[9;39H" + left + " " * 21 + " Help ? Keybindings " + " " * 21 + right)
            self.assertFalse(self.term.screen.help_matches(True))
            self.assertFalse(self.term.screen.help_matches(False))
            self.feed("\x1b[32;39H" + lower + " " * 62 + other)
            self.assertTrue(self.term.screen.help_matches(True))
            self.feed("\x1b[9;1H\x1b[2K")
            self.assertFalse(self.term.screen.help_matches(False))
            self.feed("\x1b[32;1H\x1b[2K")
            self.assertTrue(self.term.screen.help_matches(False))

    def test_unicode_help_edges_on_small_terminal(self):
        self.feed("\x1b[1;9H╭" + "─" * 21 + " Help — Keybindings " + "─" * 21 + "╮")
        self.feed("\x1b[24;9H╰" + "─" * 62)
        self.assertFalse(self.term.screen.help_matches(True))
        self.feed("╯")
        self.assertTrue(self.term.screen.help_matches(True))
        self.feed("\x1b[1;9H \x1b[24;1H\x1b[2K")
        self.assertFalse(self.term.screen.help_matches(False))
        self.feed("\x1b[1;1H\x1b[2K")
        self.assertTrue(self.term.screen.help_matches(False))

    def test_help_waits_for_a_real_change(self):
        self.term.write.side_effect = lambda _: self.feed("\x1b[4;1HKeybindings")
        with self.assertRaisesRegex(AssertionError, "Timed out"):
            self.term.measure_change("?", lambda: self.term.screen.help_matches(True), "help", timeout=.01)
        self.term.write.assert_called_once_with("?")

    def test_shrinking_does_not_turn_a_reading_into_the_cpu_page(self):
        self.term.screen.resize(lines=40, columns=140)
        self.feed("\x1b[19;1H│" + " " * 44 + "CPU 10%")
        self.term.screen.resize(lines=24, columns=80)
        self.assertIn("CPU", self.term.lines()[2])
        self.assertFalse(self.term.screen.shows_section("CPU"))
        self.term.write.side_effect = lambda _: self.feed("\x1b[24;1Hnew reading")
        with self.assertRaisesRegex(AssertionError, "Timed out"):
            self.term.section("2", "CPU", "resize CPU", timeout=.01)
        self.term.write.assert_called_once_with("2")

    def test_already_visible_page_is_not_a_measurement(self):
        self.feed("\x1b[3;1H+ Overview " + "-" * 68 + "+")
        with self.assertRaisesRegex(AssertionError, "Already on"):
            self.term.section("1", "Overview", "default overview", timeout=.01)
        self.term.write.assert_not_called()

    def test_wait_for_the_reader_without_polling_or_resending(self):
        # The first read is an unrelated update. The next two finish the heading.
        key_sent = threading.Event()
        self.term.write.side_effect = lambda _: key_sent.set()

        def reply():
            if key_sent.wait(1):
                self.feed("\x1b[3;1H│ CPU")
                self.feed("\x1b[3;1H╭ CPU ")
                self.feed("─" * 73 + "╮")

        reader = threading.Thread(target=reply)
        reader.start()
        try:
            timing = self.term.section("2", "CPU", "CPU", timeout=1)
            self.assertGreater(timing["input_ms"], 0)
            self.assertGreater(timing["decoded_chars"], 0)
            self.assertEqual(timing["decoder_cpu_ms"], 0)
        finally:
            reader.join(2)
        self.assertFalse(reader.is_alive())
        self.term.write.assert_called_once_with("2")

    @unittest.skipIf(os.name == "nt", "ConPTY already returns Unicode")
    def test_split_utf8_sequence_is_not_end_of_file(self):
        self.term.decoder = codecs.getincrementaldecoder("utf-8")("replace")
        self.term.fd = -1
        self.term.closed = False
        self.term.tail = ""
        data = ("╭ CPU " + "─" * 73 + "╮").encode("utf-8")
        with patch.object(pty.os, "read", side_effect=[b"\x1b[3;1H", data[:1], data[1:2], data[2:], b""]):
            self.term.read()
        self.assertIsNone(self.term.reader_error)
        self.assertGreaterEqual(self.term.decode_cpu_ns, 0)
        self.assertTrue(self.term.screen.shows_section("CPU"))


if __name__ == "__main__":
    unittest.main()
