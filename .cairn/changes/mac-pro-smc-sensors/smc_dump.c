// SPDX-License-Identifier: GPL-2.0
#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/mfd/macsmc.h>
#include <linux/string.h>

static bool want_type(u32 t)
{
	char s[5] = { (t >> 24) & 0xff, (t >> 16) & 0xff, (t >> 8) & 0xff, t & 0xff, 0 };

	return !strcmp(s, "sp78") || !strcmp(s, "flt ") || !strcmp(s, "fpe2") ||
	       !strcmp(s, "ioft") || !strcmp(s, "ui8 ") || !strcmp(s, "ui16") ||
	       !strcmp(s, "ui32") || !strcmp(s, "si16");
}

static int dump_one(struct device *dev, void *data)
{
	struct apple_smc *smc;
	u8 buf[64];
	u32 i, count;
	int ret;

	if (!dev->driver || strcmp(dev->driver->name, "macsmc"))
		return 0;
	smc = dev_get_drvdata(dev);
	if (!smc)
		return 0;

	count = smc->key_count;
	pr_info("smc_dump: key_count=%u\n", count);
	for (i = 0; i < count; i++) {
		smc_key key;
		struct apple_smc_key_info info;

		if (apple_smc_get_key_by_index(smc, i, &key))
			continue;
		if (apple_smc_get_key_info(smc, key, &info))
			continue;
		if (!want_type(info.type_code) || info.size == 0 || info.size > sizeof(buf))
			continue;
		memset(buf, 0, sizeof(buf));
		ret = apple_smc_read(smc, key, buf, info.size);
		if (ret && ret != -EINTR)
			continue;
		pr_info("smc_dump: %c%c%c%c type=%c%c%c%c size=%u flags=%02x data=%*phN\n",
			(key >> 24) & 0xff, (key >> 16) & 0xff, (key >> 8) & 0xff, key & 0xff,
			(info.type_code >> 24) & 0xff, (info.type_code >> 16) & 0xff,
			(info.type_code >> 8) & 0xff, info.type_code & 0xff,
			info.size, info.flags, info.size, buf);
	}
	return 1;
}

static int __init smc_dump_init(void)
{
	int found = bus_for_each_dev(&platform_bus_type, NULL, NULL, dump_one);

	if (found <= 0)
		pr_err("smc_dump: no macsmc device (%d)\n", found);
	return 0;
}

static void __exit smc_dump_exit(void) {}

module_init(smc_dump_init);
module_exit(smc_dump_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Dump Apple SMC numeric keys for sensor discovery");
