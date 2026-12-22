# Workship

Owner-only phone app of Wrapstick Foods:
- **Spice unit** – raw materials, recipes, batches (manufacturing), transfers to the store.
- **Suppliers** – local suppliers (Tanwar Kirana, Amjad Eggs, Milk & Paneer …): slips read by the
  slip reader, checked against usual rates, ledger, payments, "Pay now" alerts.
  Payments also count in the DayClose P&L as a common expense of QSR + 1 No.

Same database and logins as Restockk (Supabase project "Wrapstick Inventory Management Tool");
only the Owner login can open it. Database updates live in the Restockk repo (`database/`).
Builds: GitHub Actions → releases (phone app). The signing key is the repo secret SIGNING_BUNDLE.
