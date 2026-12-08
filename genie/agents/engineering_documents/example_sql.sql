-- Configure > Instructions > SQL queries: one entry per block (title = the comment, query = the SQL)

-- Inspection findings by severity
SELECT severity, COUNT(*) AS findings FROM <catalog>.<schema_prefix>docs.extracted_inspection_findings GROUP BY severity ORDER BY findings DESC;

-- Certificates expiring before a date
SELECT certificate_no, issued_to, expiry_date FROM <catalog>.<schema_prefix>docs.extracted_certificates WHERE DATE(expiry_date) < DATE('2027-01-01') ORDER BY expiry_date;
