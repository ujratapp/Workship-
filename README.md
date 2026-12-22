# Workship

Owner-only phone app of Wrapstick Foods:
- **Spice unit** – raw materials, recipes, batches (manufacturing), transfers to the store.
- **Suppliers** – local suppliers (Tanwar Kirana, Amjad Eggs, Milk & Paneer …): slips read by the
  slip reader, checked against usual rates, ledger, payments, "Pay now" alerts.
  Payments also count in the DayClose P&L as a common expense of QSR + 1 No.

Same database and logins as Restockk (Supabase project "Wrapstick Inventory Management Tool");
only the Owner login can open it. Database updates live in the Restockk repo (`database/`).
Builds: the workflow "Build Workship" in ujratapp/Restockk (it holds the signing key) builds this code and
publishes it as Restockk's pre-release `workship-latest`, where the app's updater looks.
