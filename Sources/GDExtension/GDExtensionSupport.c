//
//  GDExtensionBridge.c.c
//  
//
//  Created by Miguel de Icaza on 3/24/23.
//
#include <stdio.h>
#include "GDExtension.h"
#include "GDExtensionSupport.h"

static intptr_t free_observer_count = 0;

void swiftgodot_free_observer_count_add(intptr_t delta) {
    __atomic_fetch_add(&free_observer_count, delta, __ATOMIC_RELEASE);
}

int swiftgodot_has_free_observers(void) {
    return __atomic_load_n(&free_observer_count, __ATOMIC_ACQUIRE) != 0;
}
