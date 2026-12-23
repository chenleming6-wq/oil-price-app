import SwiftUI
import UIKit

/// 兼容 iOS 14 的导航容器：iOS 16+ 使用 NavigationStack，iOS 14/15 回退到 NavigationView（Stack 样式）
struct CompatNavigationStack<Content: View>: View {
    private let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack { content() }
        } else {
            NavigationView { content() }
                .navigationViewStyle(StackNavigationViewStyle())
        }
    }
}

extension View {
    /// iOS 16+ 用 `navigationDestination(isPresented:)`；iOS 14/15 用隐藏的 NavigationLink 兜底
    @ViewBuilder
    func compatNavigationDestination<Destination: View>(
        isActive: Binding<Bool>,
        @ViewBuilder destination: @escaping () -> Destination
    ) -> some View {
        if #available(iOS 16.0, *) {
            self.navigationDestination(isPresented: isActive, destination: destination)
        } else {
            self.background(
                NavigationLink(destination: destination(), isActive: isActive) {
                    EmptyView()
                }
                .hidden()
            )
        }
    }

    /// iOS 15+ 使用系统 `.refreshable`；iOS 14 使用下拉手势兜底（顶部出现转圈 + 触发刷新）
    @ViewBuilder
    func compatRefreshable(action: @escaping () async -> Void) -> some View {
        if #available(iOS 15.0, *) {
            self.refreshable {
                await action()
            }
        } else {
            self.modifier(LegacyPullToRefresh(action: action))
        }
    }

    /// iOS 16+ 使用 `.task`；iOS 14/15 在 onAppear 时启动任务
    @ViewBuilder
    func compatTask(_ action: @escaping () async -> Void) -> some View {
        if #available(iOS 15.0, *) {
            self.task {
                await action()
            }
        } else {
            self.onAppear {
                Task {
                    await action()
                }
            }
        }
    }

    /// iOS 16+ 弹出大号 sheet（带搜索框的地区选择需要更大高度）
    @ViewBuilder
    func compatLargeSheet() -> some View {
        if #available(iOS 16.0, *) {
            self.presentationDetents([.large])
        } else {
            self
        }
    }

    /// 搜索框通用键盘配置（iOS 15+ 才有这些修饰符）
    @ViewBuilder
    func compatSearchField() -> some View {
        if #available(iOS 15.0, *) {
            self
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
        } else {
            self
        }
    }

    /// iOS 16+ 滚动时立即收起键盘
    @ViewBuilder
    func compatScrollDismissKeyboard() -> some View {
        if #available(iOS 16.0, *) {
            self.scrollDismissesKeyboard(.immediately)
        } else {
            self
        }
    }

    /// iOS 15+ 用 `animation(_:value:)`；iOS 14 回退到 `animation(_:)`
    @ViewBuilder
    func compatAnimation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        if #available(iOS 15.0, *) {
            self.animation(animation, value: value)
        } else {
            self.animation(animation)
        }
    }
}

/// iOS 14 下拉刷新兜底：在屏幕上部开始向下拖动超过阈值即触发刷新
private struct LegacyPullToRefresh: ViewModifier {
    let action: () async -> Void
    @State private var isRefreshing = false
    @State private var armed = true

    func body(content: Content) -> some View {
        ZStack(alignment: .top) {
            content
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20, coordinateSpace: .local)
                        .onChanged { value in
                            guard armed, !isRefreshing else { return }
                            guard value.startLocation.y < 150,
                                  value.translation.height > 80,
                                  abs(value.translation.width) < 90 else { return }
                            armed = false
                            isRefreshing = true
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            Task { @MainActor in
                                await action()
                                isRefreshing = false
                            }
                        }
                        .onEnded { _ in
                            armed = true
                        }
                )

            if isRefreshing {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: AppColor.text))
                    .padding(.top, 6)
            }
        }
    }
}

/// 兼容 iOS 14 的"内容不足一屏也可回弹"（iOS 16.4+ 才有 scrollBounceBehavior）
struct CompatAlwaysBounce: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 16.4, *) {
            content.scrollBounceBehavior(.always, axes: .vertical)
        } else {
            content
        }
    }
}
