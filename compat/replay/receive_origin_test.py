"""I6, I7, I13. Preserve the original failing receive during reduction."""
import unittest

import mailbox_prop as prop
import mailbox_shrink as shrink


def miss_tags(plan, only_last=False):
    # One sender and tag. Miss every tag query, or only the last message.
    queue, rows = [], []
    for name, args in prop.numbered(plan):
        if name == "batch":
            queue.extend(args)
            rows.append(queue.copy())
        elif name == "wake":
            queue.append(args)
            rows.append([[args[0], 0, args[2]]])
        elif queue and (name == "any" or (name == "tag" and only_last and len(queue) > 1)):
            rows.append([queue.pop(0)])
        else:
            rows.append([])
    try:
        prop.check(plan, rows + [queue])
    except prop.Failure as error:
        return error


class ReceiveOrigin(unittest.TestCase):
    def test_first_tag_cannot_be_replaced_by_second(self):
        first = [["batch", [1, 1]], ["tag", 1]]
        second = [["wake", 1, 1], ["tag", 1]]
        plan = first + second
        error = miss_tags(plan)
        self.assertEqual(error.kind, "receive-tag")
        # Even the step, serial and entire diagnostic coincide after deletion.
        self.assertEqual(str(error), str(miss_tags(second)))
        small, _ = shrink.minimize(plan, error, miss_tags)
        self.assertEqual(small, first)

    def test_removing_a_send_can_move_the_miss_to_an_earlier_query(self):
        def fault(case):
            return miss_tags(case, only_last=True)

        batch = ["batch", [1, 1], [1, 1]]
        plan = [batch, ["tag", 1], ["tag", 1]]
        # Removing either send leaves both queries, but the first now fails.
        self.assertIn("step 3", str(fault(plan)))
        self.assertIn("step 2", str(fault([batch[:2], *plan[1:]])))
        small, _ = shrink.minimize(plan, fault(plan), fault)
        self.assertEqual(small, [batch, ["any"], ["tag", 1]])

    def test_same_tag_can_move_and_be_renamed(self):
        plan = [["miss"], ["batch", [1, 2]], ["tag", 2]]
        small, _ = shrink.minimize(plan, miss_tags(plan), miss_tags)
        self.assertEqual(small, [["batch", [1, 1]], ["tag", 1]])


class DeletionsOnly(unittest.TestCase):
    def test_original_query_survives_deletions(self):
        tag = ["tag", 1]
        first = [["batch", [1, 1]], tag]
        plan = first + [["wake", 1, 1], tag]
        small, _ = prop.minimize(plan, miss_tags(plan), miss_tags)
        self.assertEqual(small, first)


if __name__ == "__main__":
    unittest.main()
