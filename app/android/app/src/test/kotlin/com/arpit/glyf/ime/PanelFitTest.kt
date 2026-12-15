package com.arpit.glyf.ime

import org.junit.Assert.assertEquals
import org.junit.Test

/** The Buy panel never cuts its button off (16 Dec 2026): it is as tall as
 *  the keys, or as tall as its cards and button when they need more. */
class PanelFitTest {
    @Test fun keepsTheKeysHeightWhenTheContentFits() = assertEquals(700, PanelFit.height(floor = 700, content = 640))
    @Test fun growsWhenTheContentNeedsMore() = assertEquals(820, PanelFit.height(floor = 700, content = 820))
}
