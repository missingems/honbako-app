package suwayomi.tachidesk.manga.impl.util.lang;

import kotlin.ResultKt;
import kotlin.coroutines.Continuation;
import kotlin.coroutines.SafeContinuation;
import kotlin.coroutines.intrinsics.IntrinsicsKt;
import rx.Observable;
import rx.Subscriber;

public final class RxCoroutineBridgeKt {
    private RxCoroutineBridgeKt() {}

    public static <T> Object awaitSingle(Observable<T> observable, Continuation<? super T> caller) {
        SafeContinuation<T> waiting = new SafeContinuation<>(IntrinsicsKt.intercepted((Continuation<T>) caller));
        observable.single().subscribe(new Subscriber<T>() {
            private T value;
            @Override public void onNext(T next) { value = next; }
            @Override public void onCompleted() { waiting.resumeWith(value); }
            @Override public void onError(Throwable error) { waiting.resumeWith(ResultKt.createFailure(error)); }
        });
        return waiting.getOrThrow();
    }
}
