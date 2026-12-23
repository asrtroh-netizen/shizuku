package rikka.shizuku.common.util;

import android.content.pm.UserInfo;

import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;
import java.util.Collection;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

/**
 * Enumerates Android users across {@code IUserManager.getUsers} signature changes.
 *
 * HiddenApi 4.4.0 calls {@code getUsers(ZZZ)} on API 30+, but Android 16 QPR3 / 17
 * restored {@code getUsers(Z)}. Looking up the method on the live binder avoids
 * baking in {@code SDK_INT}, which cannot tell those Android 16 builds apart.
 */
public final class UserManagerCompat {

    private UserManagerCompat() {
    }

    public static List<UserInfo> getUsers(
            boolean excludePartial, boolean excludeDying, boolean excludePreCreated)
            throws ReflectiveOperationException {
        return invokeGetUsers(getUserManager(), excludePartial, excludeDying, excludePreCreated);
    }

    public static Collection<Integer> getUserIdsNoThrow() {
        return getUserIdsNoThrow(true, true, true);
    }

    public static Collection<Integer> getUserIdsNoThrow(
            boolean excludePartial, boolean excludeDying, boolean excludePreCreated) {
        Set<Integer> ids = new LinkedHashSet<>();
        try {
            for (UserInfo user : getUsers(excludePartial, excludeDying, excludePreCreated)) {
                if (user != null) {
                    ids.add(user.id);
                }
            }
        } catch (Throwable ignored) {
            ids.add(0);
        }
        return ids;
    }

    @SuppressWarnings("unchecked")
    static List<UserInfo> invokeGetUsers(
            Object userManager,
            boolean excludePartial,
            boolean excludeDying,
            boolean excludePreCreated) throws ReflectiveOperationException {
        Method threeArg = findGetUsers(userManager.getClass(), boolean.class, boolean.class, boolean.class);
        if (threeArg != null) {
            try {
                Object result = invoke(threeArg, userManager, excludePartial, excludeDying, excludePreCreated);
                return result == null ? Collections.emptyList() : (List<UserInfo>) result;
            } catch (NoSuchMethodException ignored) {
                // Live binder may expose the compile stub's three-arg method and still reject it.
            }
        }

        Method oneArg = findGetUsers(userManager.getClass(), boolean.class);
        if (oneArg != null) {
            Object result = invoke(oneArg, userManager, excludeDying);
            return result == null ? Collections.emptyList() : (List<UserInfo>) result;
        }

        throw new NoSuchMethodException("IUserManager.getUsers(Z) / getUsers(ZZZ)");
    }

    private static Object getUserManager() throws ReflectiveOperationException {
        Class<?> servicesClass = Class.forName("rikka.hidden.compat.Services");
        var field = servicesClass.getDeclaredField("userManager");
        field.setAccessible(true);
        Object service = field.get(null);
        return service.getClass().getMethod("get").invoke(service);
    }

    private static Method findGetUsers(Class<?> type, Class<?>... parameterTypes) {
        try {
            return type.getMethod("getUsers", parameterTypes);
        } catch (NoSuchMethodException ignored) {
            return null;
        }
    }

    private static Object invoke(Method method, Object receiver, Object... args)
            throws ReflectiveOperationException {
        try {
            return method.invoke(receiver, args);
        } catch (InvocationTargetException e) {
            Throwable cause = e.getCause();
            if (cause instanceof ReflectiveOperationException) {
                throw (ReflectiveOperationException) cause;
            }
            if (cause instanceof NoSuchMethodError) {
                throw new NoSuchMethodException(cause.getMessage());
            }
            if (cause instanceof RuntimeException) {
                throw (RuntimeException) cause;
            }
            if (cause instanceof Error) {
                throw (Error) cause;
            }
            throw e;
        } catch (NoSuchMethodError e) {
            throw new NoSuchMethodException(e.getMessage());
        }
    }
}
