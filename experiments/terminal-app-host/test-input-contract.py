#!/usr/bin/env python3
"""Model the required atomic client contract. Never produces a macOS input event."""

from dataclasses import dataclass, replace
import unittest


@dataclass(frozen=True)
class Binding:
    server_instance: str
    client_instance: str
    session: str
    tab: str
    block: str
    process_instance: str
    window_id: int
    focus_generation: int


class FakeRexClient:
    """The client must own both validation and dispatch in the same operation."""

    def __init__(self, active):
        self.active = active
        self.deliveries = []

    def deliver_if_current(self, expected, hit, click):
        if len(self.active) != 1:
            return False
        current = self.active[0]
        if expected != current or hit != (current.process_instance, current.window_id):
            return False
        self.deliveries.append((current.block, click))
        return True


class NativeInputContract(unittest.TestCase):
    def setUp(self):
        self.one = Binding("server", "client", "session", "tab", "first", "rex-pid+start", 41, 7)
        self.two = replace(self.one, tab="other-tab", block="second", window_id=42, focus_generation=8)
        self.client = FakeRexClient([self.one])

    def test_exact_window_and_block_get_a_click(self):
        self.assertTrue(self.client.deliver_if_current(self.one, ("rex-pid+start", 41), "click"))
        self.assertEqual(self.client.deliveries, [("first", "click")])

    def test_unrelated_window_in_same_process_never_gets_click(self):
        self.assertFalse(self.client.deliver_if_current(self.one, ("rex-pid+start", 42), "click"))
        self.assertEqual(self.client.deliveries, [])

    def test_recycled_window_number_or_new_process_never_gets_click(self):
        self.assertFalse(self.client.deliver_if_current(self.one, ("rex-new-start", 41), "click"))
        self.assertEqual(self.client.deliveries, [])

    def test_focus_is_revalidated_for_each_click_and_no_redirect(self):
        self.assertTrue(self.client.deliver_if_current(self.one, ("rex-pid+start", 41), "before"))
        self.client.active = [self.two]
        self.assertFalse(self.client.deliver_if_current(self.one, ("rex-pid+start", 41), "after"))
        self.assertFalse(self.client.deliver_if_current(self.one, ("rex-pid+start", 42), "wrong target"))
        self.assertTrue(self.client.deliver_if_current(self.two, ("rex-pid+start", 42), "fresh binding"))
        self.assertEqual(self.client.deliveries, [("first", "before"), ("second", "fresh binding")])

    def test_focus_return_requires_fresh_generation(self):
        self.client.active = [replace(self.one, focus_generation=9)]
        self.assertFalse(self.client.deliver_if_current(self.one, ("rex-pid+start", 41), "stale"))
        self.assertEqual(self.client.deliveries, [])

    def test_missing_ambiguous_or_foreign_client_bindings_do_not_route(self):
        for candidates in ([], [self.one, self.two], [replace(self.one, client_instance="foreign")],
                           [replace(self.one, server_instance="replacement")]):
            with self.subTest(candidates=candidates):
                self.client.active = candidates
                self.assertFalse(self.client.deliver_if_current(self.one, ("rex-pid+start", 41), "click"))
        self.assertEqual(self.client.deliveries, [])


if __name__ == "__main__":
    unittest.main()
