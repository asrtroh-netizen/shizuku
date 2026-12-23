package rikka.shizuku.common.util;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertTrue;

import android.content.pm.UserInfo;

import org.junit.Test;

import java.util.Collections;
import java.util.List;

public class UserManagerCompatTest {

    @Test
    public void invokeGetUsers_prefersThreeArgWhenBothExist() throws Exception {
        FakeBoth manager = new FakeBoth();
        UserManagerCompat.invokeGetUsers(manager, true, true, true);
        assertEquals(1, manager.threeArgCalls);
        assertEquals(0, manager.oneArgCalls);
        assertTrue(manager.lastExcludePartial);
        assertTrue(manager.lastExcludeDying);
        assertTrue(manager.lastExcludePreCreated);
    }

    @Test
    public void invokeGetUsers_usesOneArgWhenThreeArgMissing() throws Exception {
        FakeOneArg manager = new FakeOneArg();
        UserManagerCompat.invokeGetUsers(manager, true, false, true);
        assertEquals(1, manager.oneArgCalls);
        assertEquals(false, manager.lastExcludeDying);
    }

    @Test
    public void invokeGetUsers_fallsBackToOneArgWhenThreeArgRejected() throws Exception {
        FakeThreeArgRejected manager = new FakeThreeArgRejected();
        UserManagerCompat.invokeGetUsers(manager, true, true, true);
        assertEquals(1, manager.threeArgCalls);
        assertEquals(1, manager.oneArgCalls);
        assertEquals(true, manager.lastExcludeDying);
    }

    public static final class FakeBoth {
        int threeArgCalls;
        int oneArgCalls;
        boolean lastExcludePartial;
        boolean lastExcludeDying;
        boolean lastExcludePreCreated;

        public List<UserInfo> getUsers(
                boolean excludePartial, boolean excludeDying, boolean excludePreCreated) {
            threeArgCalls++;
            lastExcludePartial = excludePartial;
            lastExcludeDying = excludeDying;
            lastExcludePreCreated = excludePreCreated;
            return Collections.emptyList();
        }

        public List<UserInfo> getUsers(boolean excludeDying) {
            oneArgCalls++;
            lastExcludeDying = excludeDying;
            return Collections.emptyList();
        }
    }

    public static final class FakeThreeArgRejected {
        int threeArgCalls;
        int oneArgCalls;
        boolean lastExcludeDying;

        public List<UserInfo> getUsers(
                boolean excludePartial, boolean excludeDying, boolean excludePreCreated) {
            threeArgCalls++;
            throw new NoSuchMethodError("getUsers(ZZZ)");
        }

        public List<UserInfo> getUsers(boolean excludeDying) {
            oneArgCalls++;
            lastExcludeDying = excludeDying;
            return Collections.emptyList();
        }
    }

    public static final class FakeOneArg {
        int oneArgCalls;
        boolean lastExcludeDying;

        public List<UserInfo> getUsers(boolean excludeDying) {
            oneArgCalls++;
            lastExcludeDying = excludeDying;
            return Collections.emptyList();
        }
    }
}
