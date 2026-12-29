%{
  id: "stock.write-off",
  kind: :task,
  title: "Write off stock",
  summary: "Remove damaged or lost stock, with a reason.",
  page: "/stock/adjustments",
  module: "stock",
  requires: ["stock.create"],
  keywords: ["write off", "damaged stock"],
  questions: ["How do I write off damaged stock?"],
  related: ["stock.approve"]
}
---
WRITE-OFF-STEPS
1. Open **Stock > Adjustments**.
2. Click **Write off**.
