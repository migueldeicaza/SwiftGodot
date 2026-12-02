//
//  GDExtensionSupport.c.h
//  
//
//  Created by Miguel de Icaza on 3/24/23.
//

#ifndef GDExtensionSupport_c_h
#define GDExtensionSupport_c_h

#include <stdio.h>
#include <stdint.h>
#include <gdextension_interface.h>

/// This is called with its lock held.
void swiftgodot_free_observer_count_add(intptr_t delta);

/// This does not use a lock so checking is cheap
int swiftgodot_has_free_observers(void);

//typedef GDExtensionBool (*DEMO_ENTRY_POINT)(const GDExtensionInterface *p_interface, GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization);

#endif /* GDExtensionSupport_c_h */
