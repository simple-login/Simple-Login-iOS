//
//  MainView.swift
//  SimpleLogin
//
//  Created by Thanh-Nhon Nguyen on 31/08/2021.
//

import AlertToast
import LocalAuthentication
import SimpleLoginPackage
import StoreKit
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var session: Session
    @EnvironmentObject private var reachabilityObserver: ReachabilityObserver
    @Environment(\.managedObjectContext) private var managedObjectContext
    @Environment(\.scenePhase) var scenePhase
    @StateObject private var viewModel = MainViewModel()
    @State private var selectedItem = TabBarItem.aliases
    @State private var upgradeNeeded = false
    @State private var selectedSheet: Sheet?
    @State private var createdAlias: Alias?
    @AppStorage(kDidShowTips) private var didShowTips = false
    @AppStorage(kLaunchCount) private var launchCount = 0
    @AppStorage(kAliasCreationCount) private var aliasCreationCount = 0
    let onLogOut: () -> Void

    private enum Sheet {
        case tips, createAlias
    }

    var body: some View {
        let showingBiometricAuthFailureAlert = Binding<Bool>(get: {
            viewModel.biometricAuthFailed
        }, set: { isShowing in
            if !isShowing {
                viewModel.handledBiometricAuthFailure()
            }
        })

        let showingSheet = Binding<Bool>(get: {
            selectedSheet != nil
        }, set: { isShowing in
            if !isShowing {
                selectedSheet = nil
            }
        })

        tabView
        .emptyPlaceholder(isEmpty: !viewModel.canShowDetails, useZStack: true) {
            ZStack {
                Color(.systemBackground)
                Image(systemName: "lock.circle")
                    .resizable()
                    .scaledToFit()
                    .frame(width: UIScreen.main.bounds.width / 2)
                    .foregroundColor(.secondary)
                    .opacity(0.1)
            }
            .onAppear {
                viewModel.biometricallyAuthenticate()
            }
            .alert(isPresented: showingBiometricAuthFailureAlert) {
                biometricAuthFailureAlert
            }
        }
        .onChange(of: scenePhase) { newPhase in
            if scenePhase == .background, newPhase == .inactive {
                viewModel.requestAuthenticationIfNeeded()
            }
        }
        .onAppear {
            if !didShowTips {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    selectedSheet = .tips
                }
            }
            launchCount += 1
        }
        .sheet(isPresented: showingSheet) {
            switch selectedSheet {
            case .tips:
                TipsView(isFirstTime: true)
                    .onAppear {
                        didShowTips = true
                    }
            case .createAlias:
                CreateAliasView(
                    session: session,
                    mode: nil,
                    onCreateAlias: { createdAlias in
                        aliasCreationCount += 1
                        if launchCount >= 10, aliasCreationCount >= 5 {
                            if let scene = UIApplication.shared
                                .connectedScenes
                                .first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
                                if !ProcessInfo.processInfo.isiOSAppOnMac {
                                    // Only ask for reviews when not in macOS because macOS doesn't respect
                                    // the 3 time per year limit so users are prompted after every alias creations
                                    SKStoreReviewController.requestReview(in: scene)
                                }
                            }
                        }
                        self.createdAlias = createdAlias
                        self.selectedItem = .aliases
                    },
                    onCancel: nil,
                    onOpenMyAccount: beginUpgradeFlow)
            case .none:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var tabView: some View {
        if #available(iOS 26, *) {
            // Native glass tab bar, "+" takes the separated trailing slot and never becomes selected
            TabView(selection: Binding(get: { selectedItem }, set: { item in
                if item == .create {
                    openCreateAlias()
                } else {
                    selectedItem = item
                }
            })) {
                SwiftUI.Tab(TabBarItem.aliases.title, systemImage: TabBarItem.aliases.image, value: .aliases) {
                    aliasesView
                }
                SwiftUI.Tab(TabBarItem.advanced.title, systemImage: TabBarItem.advanced.image, value: .advanced) {
                    AdvancedView()
                }
                SwiftUI.Tab(TabBarItem.settings.title, systemImage: TabBarItem.settings.image, value: .settings) {
                    SettingsView()
                }
                SwiftUI.Tab(TabBarItem.myAccount.title, systemImage: TabBarItem.myAccount.image, value: .myAccount) {
                    accountView
                }
                SwiftUI.Tab(TabBarItem.create.title, systemImage: TabBarItem.create.image, value: .create, role: createTabRole) {
                    EmptyView()
                }
            }
            .tint(.slPurple)
            .ignoresSafeArea(.keyboard)
        } else {
            TabView(selection: $selectedItem) {
                aliasesView
                    .tag(TabBarItem.aliases)
                    .hiddenSystemTabBar()

                AdvancedView()
                    .tag(TabBarItem.advanced)
                    .hiddenSystemTabBar()

                accountView
                    .tag(TabBarItem.myAccount)
                    .hiddenSystemTabBar()

                SettingsView()
                    .tag(TabBarItem.settings)
                    .hiddenSystemTabBar()
            }
            .ignoresSafeArea(.keyboard)
            .safeAreaInset(edge: .bottom) {
                MainTabBar(selectedItem: $selectedItem, onSelectCreate: openCreateAlias)
                // Non-transparent but very pale color to prevent underlying tabs from being tapped
                    .background(Color.white.opacity(0.01))
            }
        }
    }

    @available(iOS 26, *)
    private var createTabRole: TabRole {
        if #available(iOS 27, *) {
            .prominent
        } else {
            .search
        }
    }

    private var aliasesView: some View {
        AliasesView(session: session,
                    reachabilityObserver: reachabilityObserver,
                    managedObjectContext: managedObjectContext,
                    createdAlias: $createdAlias,
                    onUpgrade: beginUpgradeFlow)
    }

    private var accountView: some View {
        AccountView(session: session,
                    upgradeNeeded: $upgradeNeeded,
                    onLogOut: onLogOut)
    }

    private func openCreateAlias() {
        Vibration.light.vibrate()
        selectedSheet = .createAlias
    }

    private var biometricAuthFailureAlert: Alert {
        Alert(title: Text("Authentication failed"),
              message: Text("This account is protected, you must authenticate to continue."),
              primaryButton: .default(Text("Try again"), action: viewModel.biometricallyAuthenticate),
              secondaryButton: .destructive(Text("Log out"), action: onLogOut))
    }

    private func beginUpgradeFlow() {
        upgradeNeeded = true
        selectedItem = .myAccount
    }
}

final class MainViewModel: ObservableObject {
    @Published private(set) var canShowDetails = false
    @Published private(set) var biometricAuthFailed = false
    @AppStorage(kBiometricAuthEnabled) private var biometricAuthEnabled = false
    @AppStorage(kUltraProtectionEnabled) private var ultraProtectionEnabled = false

    init() {
        canShowDetails = !biometricAuthEnabled
    }

    func handledBiometricAuthFailure() {
        self.biometricAuthFailed = false
    }

    func biometricallyAuthenticate() {
        let context = LAContext()
        context.localizedFallbackTitle = "Or use your passcode"
        context.evaluatePolicy(.deviceOwnerAuthentication,
                               localizedReason: "Please authenticate") { [weak self] success, _ in
            guard let self = self else { return }
            DispatchQueue.main.async {
                if success {
                    self.canShowDetails = true
                } else {
                    self.biometricAuthFailed = true
                }
            }
        }
    }

    func requestAuthenticationIfNeeded() {
        canShowDetails = !(biometricAuthEnabled && ultraProtectionEnabled)
    }
}

private extension View {
    // MainTabBar replaces the system one, otherwise iPadOS 18 shows an empty floating tab bar on top
    @ViewBuilder
    func hiddenSystemTabBar() -> some View {
        if #available(iOS 18, *) {
            // toolbar(.hidden, for: .tabBar) gets lost on iPadOS 18 after the biometric lock overlay
            background(SystemTabBarHider())
        } else if #available(iOS 16, *) {
            toolbar(.hidden, for: .tabBar)
        } else {
            self
        }
    }
}

@available(iOS 18, *)
private struct SystemTabBarHider: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ViewController { ViewController() }
    func updateUIViewController(_ uiViewController: ViewController, context: Context) {}

    final class ViewController: UIViewController {
        override func viewWillLayoutSubviews() {
            super.viewWillLayoutSubviews()
            tabBarController?.isTabBarHidden = true
        }
    }
}
