/* SPDX-FileCopyrightText: 2026 The SlotShield authors */
/* SPDX-License-Identifier: Apache-2.0 */
/* ss_prov_open.c: the card behind the driver. The tests link test/ss_prov_open_fake.c instead. */
#include "ss_prov.h"

ss_ctx *ss_prov_open(const char *device) { return ss_open(device[0] ? device : NULL); }
