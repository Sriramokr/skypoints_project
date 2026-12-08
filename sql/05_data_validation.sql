-- Each query should return zero rows (except quality issue summary).
SELECT source,member_id,COUNT(*) FROM identity_map GROUP BY source,member_id HAVING COUNT(*)>1;
SELECT member_key,COUNT(*) FROM current_members GROUP BY member_key HAVING COUNT(*)>1;
SELECT * FROM current_members WHERE member_id IS NULL OR name IS NULL OR enrollment IS NULL OR country IS NULL;
WITH routed AS (
 SELECT member_key,country,'IND' expected FROM table_india UNION ALL SELECT member_key,country,'USA' FROM table_usa
 UNION ALL SELECT member_key,country,'AUS' FROM table_australia UNION ALL SELECT member_key,country,'PHL' FROM table_philippines
 UNION ALL SELECT member_key,country,'CAN' FROM table_canada
) SELECT member_key FROM routed GROUP BY member_key HAVING COUNT(*)<>1 OR COUNT_IF(country<>expected)>0;
WITH routed AS (
 SELECT member_key,country FROM table_india UNION ALL SELECT member_key,country FROM table_usa
 UNION ALL SELECT member_key,country FROM table_australia UNION ALL SELECT member_key,country FROM table_philippines
 UNION ALL SELECT member_key,country FROM table_canada
) SELECT COALESCE(r.member_key,m.member_key) FROM routed r FULL JOIN current_members m USING(member_key)
WHERE r.member_key IS NULL OR m.member_key IS NULL OR r.country<>m.country;
SELECT member_key,txn_id,COUNT(*) FROM redemptions GROUP BY member_key,txn_id HAVING COUNT(*)>1;
SELECT * FROM redemptions WHERE miles_redeemed<0 OR txn_date>feed_date;
SELECT severity,issue,COUNT(*) FROM quality_issues GROUP BY severity,issue ORDER BY severity,issue;
