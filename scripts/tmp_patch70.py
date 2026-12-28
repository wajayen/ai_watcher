import pathlib
g = pathlib.Path('native/core/app_lan.go')
t = g.read_text(encoding='utf-8')
old = "	transportCache    map[string]*http.Transport\n"
assert t.count(old) == 1
t = t.replace(old, old + "	transportLast   map[string]time.Time\n")
old2 = "		requests: map[string]context.CancelFunc{}, transportCache: map[string]*http.Transport{},\n"
assert t.count(old2) == 1
t = t.replace(old2, old2 + "		transportLast: map[string]time.Time{},\n")
g.write_text(t, encoding='utf-8')

h = pathlib.Path('native/core/app_lan_http.go')
s = h.read_text(encoding='utf-8')
old3 = """		link.transportCache[address] = transport;
	}
"""
new3 = """		link.transportCache[address] = transport;
	}
	link.transportLast[address] = time.Now();
"""
assert s.count(old3) == 1
s = s.replace(old3, new3)

old4 = """			link.mu.Lock()
			delete(link.transportCache, address)
			link.mu.Unlock();"""
if s.count(old4) != 1:
    old4 = """			link.mu.Lock()
			delete(link.transportCache, address)
			link.mu.Unlock()"""
    new4 = """			link.mu.Lock()
			delete(link.transportCache, address)
			delete(link.transportLast, address)
			link.mu.Unlock()"""
assert s.count(old4) == 1
s = s.replace(old4, new4)

old5 = """	for address, rate := range link.rates {
		if now.Sub(rate.start) > time.Minute {
			delete(link.rates, address)
		}
	}
	rate := link.rates[host]
	if now.Sub(rate.start) > time.Second {
		rate = nativeLANRate{start: now}
	}
	rate.count++
	if len(link.rates) < 128 || link.rates[host].count > 0 {
		link.rates[host] = rate
	} else {
		rate.count = 31
	}
"""
new5 = """	for address, rate := range link.rates {
		if now.Sub(rate.start) > time.Minute {
			delete(link.rates, address)
		}
	}
	for address, last := range link.transportLast {
		if now.Sub(last) > 5*time.Minute {
			delete(link.transportLast, address)
			delete(link.transportCache, address)
		}
	}
	rate := link.rates[host]
	if now.Sub(rate.start) > time.Second {
		rate = nativeLANRate{start: now}
	}
	rate.count++
	if len(link.rates) >= 128 {
		if _, exists := link.rates[host]; !exists {
			var oldest, oldestAddress string
			for address, entry := range link.rates {
				if oldestAddress == "" || entry.start.Before(oldest) {
					oldestAddress, oldest = address, entry.start
				}
			}
			if oldestAddress != "" {
				delete(link.rates, oldestAddress)
			}
		}
	}
	link.rates[host] = rate
"""
assert s.count(old5) == 1
s = s.replace(old5, new5)
h.write_text(s, encoding='utf-8')
print('patched app_lan.go + app_lan_http.go')
