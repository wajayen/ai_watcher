import pathlib
p = pathlib.Path('native/core/app_lan.go')
t = p.read_text(encoding='utf-8')
old = """	if strings.TrimSpace(config.Name) == "" || len(config.Name) > 240 ||
		len(config.User) > 240 || !nativeLANID.MatchString(config.Account) ||
		len(config.Sources) > 128 ||
		(config.Kind != "phone" && config.Kind != "computer" && config.Kind != "tv") {
		return errors.New("设备互联配置无效")
	}
"""
assert t.count(old) == 1
new = """	if strings.TrimSpace(config.Name) == "" {
		return errors.New("设备名称不能为空")
	}
	if len(config.Name) > 240 {
		return errors.New("设备名称过长，最多 240 字")
	}
	if len(config.User) > 240 {
		return errors.New("用户名过长，最多 240 字")
	}
	if !nativeLANID.MatchString(config.Account) {
		return errors.New("账号必须是 32 位十六进制字符")
	}
	if len(config.Sources) > 128 {
		return errors.New("同步站源过多，最多 128 个")
	}
	switch config.Kind {
	case "phone", "computer", "tv":
	default:
		return errors.New("设备类型无效，请选择手机、电脑或电视")
	}
"""
t = t.replace(old, new)
p.write_text(t, encoding='utf-8')
print('field-level validation patched')
