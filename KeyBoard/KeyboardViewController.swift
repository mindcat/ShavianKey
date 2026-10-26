//
//  KeyboardViewController.swift
//  KeyBoard
//
//  Created by koteczek on 10/22/25.
//

import UIKit
import SwiftUI

class KeyboardViewController: UIInputViewController {

    private var hostingController: UIHostingController<KeyboardView>?
    private var state: KeyboardState?

    override func viewDidLoad() {
        super.viewDidLoad()
        ShavianFont.registerAll()
        setupKeyboard()
    }

    private func setupKeyboard() {
        let state = KeyboardState(proxy: textDocumentProxy)
        let hostingController = UIHostingController(rootView: KeyboardView(state: state))
        hostingController.view.backgroundColor = .clear
        hostingController.view.translatesAutoresizingMaskIntoConstraints = false

        addChild(hostingController)
        view.addSubview(hostingController.view)

        NSLayoutConstraint.activate([
            hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
            hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        hostingController.didMove(toParent: self)
        self.hostingController = hostingController
        self.state = state
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // haptics need Full Access
        Haptics.enabled = hasFullAccess
        state?.reloadSettings()
        state?.refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        state?.saveLearning()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        // cursor moved / field switched / pasted: suggestions would be stale otherwise
        state?.refresh()
    }
}
