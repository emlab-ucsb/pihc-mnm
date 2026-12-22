# US longliners that fished under more than one MMSI: IDs that share a US registration number (USA-...) in GFW's identity
# records, tested for overlap: one boat cannot be at sea under two IDs at the same time. Local data only. Run from the
# repo root.
suppressMessages(library(data.table)); options(width = 200)
chr <- c(ssvid = "character")
e <- fread("data/bq/effort_by_area_us.csv", colClasses = chr)[area_id == "WCPFC" & vessel_class == "drifting_longlines" & fishing_hours > 0]
i <- fread("data/bq/vessel_identity.csv", colClasses = "character")[ssvid %in% e$ssvid & grepl("USA-[0-9]+", vessel_record_id)]
i[, reg := sub(".*USA-([0-9]+).*", "\\1", vessel_record_id)]
p <- unique(i[, .(reg, ssvid)])[, if (.N > 1) .SD, by = reg]
nm <- i[reg %in% p$reg, .(names = paste(unique(n_shipname), collapse = " / ")), by = reg]
t <- fread(cmd = "gzip -dc data/bq/trips.csv.gz", colClasses = chr)[ssvid %in% p$ssvid & pings > 0 & !is.na(first_ping), .(ssvid, a = first_ping, z = last_ping)]
t <- merge(t, p, by = "ssvid", allow.cartesian = TRUE)
o <- t[t, on = "reg", allow.cartesian = TRUE][ssvid < i.ssvid, .(trips_at_same_time = sum(pmin(z, i.z) > pmax(a, i.a))), by = reg]
r <- merge(merge(p[, .(ids = paste(ssvid, collapse = " "), extra = .N - 1L), by = reg], nm, by = "reg"), o, by = "reg")
print(r[order(-trips_at_same_time, reg)])
n <- uniqueN(e$ssvid)
cat(n, "IDs;", n - r[trips_at_same_time == 0, sum(extra)], "boats joining only the clean cases;", n - r[, sum(extra)], "joining all with the same number\n")
b <- merge(unique(e[, .(ssvid, year = year(as.Date(month)))]), r[trips_at_same_time == 0, .(ssvid = unlist(strsplit(ids, " "))), by = reg], by = "ssvid", all.x = TRUE)
print(b[, .(ids = uniqueN(ssvid), boats = uniqueN(fcoalesce(reg, ssvid))), by = year][order(year)])
