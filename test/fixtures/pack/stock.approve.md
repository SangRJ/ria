%{
  id: "stock.approve",
  kind: :task,
  title: "Approve an adjustment",
  summary: "Post an adjustment someone else recorded.",
  page: "/stock/adjustments",
  module: "stock",
  requires: ["stock.approve"],
  keywords: ["approve adjustment"],
  questions: ["How do I approve an adjustment?", "Who approves a write off?"]
}
---
APPROVE-STEPS
1. Open the adjustment.
2. Click **Approve**.
