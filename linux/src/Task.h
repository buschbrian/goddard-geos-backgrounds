#pragma once
// Work that waits without blocking, for what is async in Swift. Everything runs on the main thread, except the work given to inBackground.
// Destroying a Task stops it: what it waits for is dropped and its locals are destroyed. Never do that from inside the same Task.
#include <QCoreApplication>
#include <QThreadPool>
#include <algorithm>
#include <coroutine>
#include <exception>
#include <functional>
#include <memory>
#include <optional>
#include <utility>
#include <vector>

template <class T> struct TaskResult {
    std::optional<T> value;
    void return_value(T v) { value.emplace(std::move(v)); }
    T take() { return std::move(*value); }
};
template <> struct TaskResult<void> {
    void return_void() {}
    void take() {}
};

/// Starts at once, and runs to its first wait.
template <class T = void> class [[nodiscard]] Task {
public:
    struct promise_type;
    using Handle = std::coroutine_handle<promise_type>;
    struct Last {
        bool await_ready() noexcept { return false; }
        std::coroutine_handle<> await_suspend(Handle h) noexcept { return h.promise().next ? h.promise().next : std::noop_coroutine(); }
        void await_resume() noexcept {}
    };
    struct promise_type : TaskResult<T> {
        std::exception_ptr error;
        std::coroutine_handle<> next;
        Task get_return_object() { return Task(Handle::from_promise(*this)); }
        std::suspend_never initial_suspend() noexcept { return {}; }
        Last final_suspend() noexcept { return {}; }
        void unhandled_exception() { error = std::current_exception(); }
    };

    Task() = default;
    Task(Task &&other) noexcept : handle(std::exchange(other.handle, {})) {}
    Task &operator=(Task &&other) noexcept {
        std::swap(handle, other.handle);
        return *this;
    }
    ~Task() { if (handle) handle.destroy(); }

    bool await_ready() const { return handle.done(); }
    void await_suspend(std::coroutine_handle<> caller) { handle.promise().next = caller; }
    T await_resume() {
        if (handle.promise().error) std::rethrow_exception(handle.promise().error);
        return handle.promise().take();
    }

private:
    explicit Task(Handle h) : handle(h) {}
    Handle handle;
};

/// Closed until it is opened once. Whoever waits goes on from the event loop, never from inside open().
class Gate {
    struct Wait;
    struct State {
        bool isOpen = false;
        std::vector<Wait *> waits;
    };
    struct Wait {
        std::shared_ptr<State> state;
        std::coroutine_handle<> caller;
        explicit Wait(std::shared_ptr<State> s) : state(std::move(s)) {}
        Wait(const Wait &) = delete;
        ~Wait() { std::erase(state->waits, this); }
        bool await_ready() const { return state->isOpen; }
        void await_suspend(std::coroutine_handle<> c) {
            caller = c;
            state->waits.push_back(this);
        }
        void await_resume() {}
    };
    std::shared_ptr<State> state = std::make_shared<State>();

public:
    void open() const {
        if (std::exchange(state->isOpen, true)) return;
        QMetaObject::invokeMethod(qApp, [state = state] {
            while (!state->waits.empty()) {
                const auto caller = state->waits.front()->caller;
                state->waits.erase(state->waits.begin());
                caller.resume();
            }
        }, Qt::QueuedConnection);
    }
    Wait operator co_await() const { return Wait(state); }
};

/// Goes on from the event loop.
inline Task<void> nextTurn() {
    Gate next;
    QMetaObject::invokeMethod(qApp, [next] { next.open(); }, Qt::QueuedConnection);
    co_await next;
}

/// Runs work on another thread. If nobody waits any more, its result is dropped.
template <class F> Task<std::invoke_result_t<F>> inBackground(F work) {
    struct Job {
        F work;
        std::optional<std::invoke_result_t<F>> value;
        std::exception_ptr error;
    };
    auto job = std::make_shared<Job>(Job{std::move(work), {}, {}});
    Gate done;
    QThreadPool::globalInstance()->start([job, done] {
        try { job->value.emplace(job->work()); } catch (...) { job->error = std::current_exception(); }
        QMetaObject::invokeMethod(qApp, [done] { done.open(); }, Qt::QueuedConnection);
    });
    co_await done;
    if (job->error) std::rethrow_exception(job->error);
    co_return std::move(*job->value);
}

/// A Task that anything may stop, also from inside itself. It starts and stops from the event loop.
class Errand {
public:
    Gate done;
    /// What it returned, or false if it threw. Empty if it was stopped.
    std::optional<bool> result;

    static std::shared_ptr<Errand> start(std::function<Task<bool>()> work) {
        auto errand = std::make_shared<Errand>();
        errand->task = errand->carry(std::move(work));
        return errand;
    }
    static void stop(const std::shared_ptr<Errand> &errand) {
        if (!errand) return;
        QMetaObject::invokeMethod(qApp, [errand] {
            if (errand->result) return;
            errand->end();
        }, Qt::QueuedConnection);
    }

    /// At once, so never from inside it.
    void end() {
        { const Task<void> gone = std::move(task); }
        done.open();
    }

private:
    Task<void> task;
    Task<void> carry(std::function<Task<bool>()> work) {
        co_await nextTurn();
        try { result = co_await work(); } catch (const std::exception &error) {
            qWarning("%s", error.what());
            result = false;
        }
        done.open();
    }
};

/// Time asleep counts too, give or take a minute.
Task<void> sleepFor(double seconds);
/// Seconds since the computer started, time asleep included.
double secondsSinceStart();
